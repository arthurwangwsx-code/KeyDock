"""只读、有界探测配置reader版本，不转换、记录或导出配置正文。"""
import json
import os
import stat
import uuid
import re

from invocation_compatibility import (_open_directory, _identity, _entry_identity, _unique_object,
                                     _reject_constant, _bounded_integer, _bounded_float)
from keydock_common import PipelineError
from cost_compatibility import valid_cost_limit

MAX_BYTES = 16 * 1_048_576
NAME = "configuration.json"


def _image_settings(value):
    if not isinstance(value, dict) or set(value) != {"defaults", "scenes", "declarations"}:
        raise ValueError("invalid image settings")
    scenes = value["scenes"]
    names = {"text", "translation", "summary", "commandExplanation", "commandProposal", "readOnlyAgent", "agent", "activity", "workflow"}
    if (value["defaults"] not in ("automatic", "disabled") or not isinstance(scenes, dict)
            or not set(scenes) <= names or any(v not in ("inherit", "automatic", "disabled") for v in scenes.values())):
        raise ValueError("invalid image policy")
    declarations = value["declarations"]
    if not isinstance(declarations, list) or len(declarations) > 64: raise ValueError("invalid image declarations")
    seen = set()
    for row in declarations:
        if not isinstance(row, dict) or set(row) != {"serviceFingerprint", "model", "requestProtocol"}:
            raise ValueError("invalid image declaration")
        fingerprint, model, protocol = row["serviceFingerprint"], row["model"], row["requestProtocol"]
        if (not isinstance(fingerprint, str) or not re.fullmatch(r"[a-f0-9]{64}", fingerprint)
                or not isinstance(model, str) or not 1 <= len(model.encode("utf-8")) <= 256
                or any(c in model for c in "\0\n\r\v\f\x85\u2028\u2029") or protocol not in ("chatCompletions", "responses")):
            raise ValueError("invalid image declaration identity")
        key = (fingerprint, model.encode("utf-8"), protocol)
        if key in seen: raise ValueError("duplicate image declaration")
        seen.add(key)


def _application_actions(value):
    # null是尚未确认的旧源，不能转换为空数组。这里只检查reader合同，不迁移数据。
    if value is None: return
    if not isinstance(value, list) or len(value) > 100: raise ValueError("invalid actions")
    seen = set()
    for action in value:
        if not isinstance(action, dict): raise ValueError("invalid action")
        identifier = uuid.UUID(action["id"])
        if identifier in seen or type(action.get("version")) is not int or action["version"] != 1:
            raise ValueError("invalid action identity")
        seen.add(identifier)
        name, application = action["name"], action["applicationID"]
        if not isinstance(name, str) or not isinstance(application, str): raise ValueError("invalid action")
        name = name.strip()
        forbidden = "\0\n\r\v\f\x85\u2028\u2029"
        if (not name or len(name.encode("utf-8")) > 160 or any(c in name for c in forbidden)
                or not application.startswith("app./") or len(application.encode("utf-8")) > 4096
                or any(c in application for c in forbidden) or not application.rstrip("/").lower().endswith(".app")
                or action.get("behavior") not in ("launchOrActivate", "toggleVisibility", "hide", "show", "showAllWindows", "requestQuit")):
            raise ValueError("invalid action")


def _workflow_parameters(value):
    if not isinstance(value, dict) or len(value) > 32: raise ValueError("invalid workflow bindings")
    size = 0
    for name, binding in value.items():
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]{0,31}", name): raise ValueError("invalid workflow field")
        if not isinstance(binding, dict) or len(binding) != 1: raise ValueError("invalid workflow binding")
        kind, body = next(iter(binding.items()))
        if kind in ("stepInput", "promptAtRun", "omit"):
            if body != {}: raise ValueError("invalid workflow binding body")
        elif kind == "literal":
            if not isinstance(body, dict) or set(body) != {"_0"}: raise ValueError("invalid workflow literal")
            literal = body["_0"]
            if not isinstance(literal, dict) or len(literal) != 1: raise ValueError("invalid typed workflow literal")
            value_kind, payload = next(iter(literal.items()))
            if not isinstance(payload, dict) or set(payload) != {"_0"}: raise ValueError("invalid typed workflow payload")
            item = payload["_0"]
            if value_kind in ("text", "choice", "path"):
                if not isinstance(item, str) or "\0" in item: raise ValueError("invalid workflow text")
                size += len(item.encode("utf-8"))
            elif value_kind == "integer":
                if type(item) is not int or not -(2**63) <= item < 2**63: raise ValueError("invalid workflow integer")
                size += len(str(item))
            elif value_kind == "boolean":
                if type(item) is not bool: raise ValueError("invalid workflow boolean")
                size += 4 if item else 5
            else: raise ValueError("invalid workflow value kind")
        else: raise ValueError("invalid workflow binding kind")
        if size > 131_072: raise ValueError("workflow values too large")




def _builtin_capabilities(value, command_count=0, mcp_count=0):
    # 安装reader只验证版本和有界引用；实际可用性仍由冻结registry决定。
    if not isinstance(value, list) or len(value) > 16 or command_count + mcp_count + len(value) > 63:
        raise ValueError("invalid builtin capability count")
    seen = set()
    for row in value:
        if not isinstance(row, dict) or set(row) != {"toolID", "toolVersion"}:
            raise ValueError("invalid builtin capability reference")
        identifier, version = row["toolID"], row["toolVersion"]
        if (not isinstance(identifier, str) or len(identifier.encode("utf-8")) > 512
                or not re.fullmatch(r"[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)+", identifier)
                or type(version) is not int or not 1 <= version <= 9_223_372_036_854_775_807):
            raise ValueError("invalid builtin capability identity")
        identity = (identifier, version)
        if identity in seen: raise ValueError("duplicate builtin capability reference")
        seen.add(identity)


def probe_configuration(root, guard=None):
    parent = descriptor = None
    try:
        if guard is not None:
            guard.assert_current()
            parent = os.dup(guard.directory)
        else:
            parent = _open_directory(root)
        if parent is None:
            return None
        before_entry = _entry_identity(parent, NAME)
        if before_entry is None:
            if _entry_identity(parent, NAME) is not None:
                raise PipelineError("Configuration changed while checking")
            if guard is not None: guard.assert_current()
            return None
        descriptor = os.open(NAME, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC, dir_fd=parent)
        info = os.fstat(descriptor)
        if (_identity(info) != before_entry or not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
                or info.st_nlink != 1 or info.st_mode & 0o022 or not 0 < info.st_size <= MAX_BYTES):
            raise PipelineError("Configuration is not a bounded owned regular file")
        chunks = []; count = 0
        while count <= MAX_BYTES:
            chunk = os.read(descriptor, min(65_536, MAX_BYTES + 1 - count))
            if not chunk: break
            chunks.append(chunk); count += len(chunk)
        if count > MAX_BYTES or _identity(info) != _identity(os.fstat(descriptor)) or _identity(info) != _entry_identity(parent, NAME):
            raise PipelineError("Configuration changed while checking")
        value = json.loads(b"".join(chunks), object_pairs_hook=_unique_object, parse_constant=_reject_constant,
                           parse_int=_bounded_integer, parse_float=_bounded_float)
        if not isinstance(value, dict): raise ValueError("invalid configuration")
        version = value.get("schemaVersion", 1)
        if type(version) is not int or version not in (1, 2, 3, 4, 5, 6, 7, 8): raise ValueError("unsupported configuration")
        commands = value.get("savedCommands")
        if commands is not None:
            if not isinstance(commands, list) or not all(isinstance(row, dict) for row in commands): raise ValueError("invalid commands")
            for row in commands:
                if "parameterForm" not in row: continue
                if version < 7: raise ValueError("new command form in legacy configuration")
                form = row["parameterForm"]
                # reader探测只核对新模式的header／形状；字段及argv语义仍由Swift有界解析器校验。
                if (not isinstance(form, dict) or set(form) != {"fields", "arguments"} or row.get("arguments") != []
                        or not isinstance(form["fields"], list) or len(form["fields"]) > 32
                        or not isinstance(form["arguments"], list) or len(form["arguments"]) > 256):
                    raise ValueError("invalid command form shape")
        workflows = value.get("workflows")
        if workflows is not None:
            if not isinstance(workflows, list) or not all(isinstance(row, dict) for row in workflows): raise ValueError("invalid workflows")
            for row in workflows:
                steps = row.get("steps")
                if not isinstance(steps, list) or not all(isinstance(step, dict) for step in steps): raise ValueError("invalid workflow steps")
                for step in steps:
                    if "commandParameters" not in step: continue
                    if version < 8: raise ValueError("new workflow parameters in legacy configuration")
                    if not isinstance(step.get("operation"), dict) or set(step["operation"]) != {"savedCommand"}:
                        raise ValueError("workflow parameters on non-command")
                    _workflow_parameters(step["commandParameters"])
        if version < 6:
            if "aiImageSettings" in value: raise ValueError("new image settings in legacy configuration")
        else:
            _image_settings(value["aiImageSettings"])
        if version == 1 and any(key in value for key in ("aiModelSettings", "aiSettingsRevision")):
            raise ValueError("new settings in legacy configuration")
        if version >= 2:
            if not isinstance(value.get("aiModelSettings"), dict) or not isinstance(value.get("aiSettingsRevision"), str):
                raise ValueError("missing model settings or revision")
            uuid.UUID(value["aiSettingsRevision"])
        if version < 3 and "savedApplicationActions" in value: raise ValueError("new actions in legacy configuration")
        if version >= 3:
            if "savedApplicationActions" not in value: raise ValueError("missing action source state")
            _application_actions(value["savedApplicationActions"])
        agents = value.get("agents")
        if version >= 4 or agents is not None:
            if not isinstance(agents, list) or not all(isinstance(row, dict) for row in agents): raise ValueError("invalid agents")
            for row in agents:
                if version < 8:
                    if "allowedBuiltinCapabilities" in row: raise ValueError("new builtin capabilities in legacy configuration")
                else:
                    commands, mcp = row.get("allowedCommandIDs", []), row.get("allowedMCPToolNames", [])
                    if not isinstance(commands, list) or len(commands) > 32 or not isinstance(mcp, list) or len(mcp) > 32:
                        raise ValueError("invalid allowed tool counts")
                    _builtin_capabilities(row["allowedBuiltinCapabilities"], len(commands), len(mcp))
                if version < 5:
                    if "estimatedCostLimit" in row: raise ValueError("new cost threshold in legacy configuration")
                elif "estimatedCostLimit" not in row or (row["estimatedCostLimit"] is not None and not valid_cost_limit(row["estimatedCostLimit"])):
                    raise ValueError("invalid or missing cost threshold state")
                if version < 4:
                    if "maxRunTokens" in row: raise ValueError("new token threshold in legacy configuration")
                else:
                    if "maxRunTokens" not in row: raise ValueError("missing token threshold state")
                    threshold = row["maxRunTokens"]
                    if threshold is not None and (type(threshold) is not int or not 1 <= threshold <= 1_000_000_000): raise ValueError("invalid token threshold")
        if guard is not None: guard.assert_current()
        return version
    except (OSError, ValueError, KeyError, TypeError, AttributeError, UnicodeError, RecursionError):
        raise PipelineError("Configuration is unavailable, changed, malformed or unsupported; data was preserved") from None
    finally:
        if descriptor is not None: os.close(descriptor)
        if parent is not None: os.close(parent)
