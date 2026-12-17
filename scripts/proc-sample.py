"""One second of a process: prints "<resident KB> <cpu %>" for a pid, read with libproc.

ps and top are not allowed in the engine's sandbox; proc_pidinfo is.
Usage: python3 -I proc-sample.py <pid>. Exits 1 if the process is gone.
"""
import ctypes
import sys
import time

PROC_PIDTASKINFO = 4


class TaskInfo(ctypes.Structure):
    _fields_ = [
        ("virtual_size", ctypes.c_uint64),
        ("resident_size", ctypes.c_uint64),
        ("total_user", ctypes.c_uint64),
        ("total_system", ctypes.c_uint64),
        ("threads_user", ctypes.c_uint64),
        ("threads_system", ctypes.c_uint64),
        ("policy", ctypes.c_int32),
        ("faults", ctypes.c_int32),
        ("pageins", ctypes.c_int32),
        ("cow_faults", ctypes.c_int32),
        ("messages_sent", ctypes.c_int32),
        ("messages_received", ctypes.c_int32),
        ("syscalls_mach", ctypes.c_int32),
        ("syscalls_unix", ctypes.c_int32),
        ("csw", ctypes.c_int32),
        ("threadnum", ctypes.c_int32),
        ("numrunning", ctypes.c_int32),
        ("priority", ctypes.c_int32),
    ]


class Timebase(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
tb = Timebase()
libc.mach_timebase_info(ctypes.byref(tb))


def read(pid):
    info = TaskInfo()
    got = libc.proc_pidinfo(pid, PROC_PIDTASKINFO, 0, ctypes.byref(info), ctypes.sizeof(info))
    if got != ctypes.sizeof(info):
        sys.exit(1)
    cpu_ns = (info.total_user + info.total_system) * tb.numer // tb.denom
    return info.resident_size, cpu_ns


pid = int(sys.argv[1])
_, cpu0 = read(pid)
t0 = time.monotonic()
time.sleep(1)
rss, cpu1 = read(pid)
elapsed_ns = (time.monotonic() - t0) * 1e9
print("%d %.3f" % (rss // 1024, 100.0 * (cpu1 - cpu0) / elapsed_ns))
