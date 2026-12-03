"""所有原生构建入口共用的Swift内部线程额度检查。"""
from pathlib import Path
import re

from keydock_common import PipelineError


def _read(log):
    path = Path(log)
    if path.stat().st_size > 64 * 1_048_576:
        raise PipelineError("Compiler concurrency log exceeds its inspection limit")
    return path.read_text(errors="replace")


def _require_threads(text):
    for line in text.splitlines():
        values = re.findall(r"(?<!\S)-num-threads(?:=|\s+)(\S+)", line)
        # Swift driver采用最后一个值，必须核对后端最终生成的命令。
        if values and values[-1].strip("\"'") != "1":
            raise PipelineError("Swift code generation exceeds the single-thread budget; build was not accepted")


def require_single_thread_codegen(log):
    """核对实际执行日志；调度器额度不能代替编译器内部线程限制。"""
    _require_threads(_read(log))


def require_single_thread_settings(log, target):
    """Xcode 27移除dry-run；预检解析后的目标设置，不把命令回显当作生效证据。"""
    sections = {}
    current = None
    for line in _read(log).splitlines():
        header = re.fullmatch(r"Build settings for action .+ and target (.+):", line.strip())
        if header:
            current = sections.setdefault(header[1], {})
            continue
        setting = re.fullmatch(r"\s+([A-Z][A-Z0-9_]+) = (.*)", line)
        if current is not None and setting:
            current[setting[1]] = setting[2].strip()
    if target not in sections:
        raise PipelineError("Resolved compiler settings are missing the expected target: " + target)
    for name, settings in sections.items():
        if name != target and "SWIFT_VERSION" not in settings:
            continue
        if settings.get("SWIFT_USE_PARALLEL_WHOLE_MODULE_OPTIMIZATION") != "NO":
            raise PipelineError("Resolved Swift settings exceed the single-thread budget: " + name)
        _require_threads(settings.get("OTHER_SWIFT_FLAGS", ""))
