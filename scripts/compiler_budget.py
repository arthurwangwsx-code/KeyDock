"""所有原生构建入口共用的Swift内部线程额度检查。"""
from pathlib import Path
import re

from keydock_common import PipelineError


def require_single_thread_codegen(log):
    """调度器限制并行任务；WMO不能在每个任务内再次占满整机。"""
    path = Path(log)
    if path.stat().st_size > 64 * 1_048_576:
        raise PipelineError("Compiler concurrency log exceeds its inspection limit")
    for line in path.read_text(errors="replace").splitlines():
        values = re.findall(r"(?<!\S)-num-threads(?:=|\s+)(\S+)", line)
        # Swift driver采用最后一个值，必须核对后端最终生成的命令。
        if values and values[-1].strip("\"'") != "1":
            raise PipelineError("Swift code generation exceeds the single-thread budget; build was not accepted")
