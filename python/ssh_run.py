#!/usr/bin/env python3
"""Run a command over ssh, answering the password prompt via pty."""
import os, pty, sys, time, select

host = sys.argv[1]
password = sys.argv[2]
cmd = sys.argv[3]

pid, fd = pty.fork()
if pid == 0:
    os.execvp("ssh", ["ssh", "-o", "StrictHostKeyChecking=no",
                      "-o", "ConnectTimeout=8",
                      "-o", "NumberOfPasswordPrompts=1",
                      "root@" + host, cmd])

output = b""
sent = False
deadline = time.time() + 60
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 1)
    if fd in r:
        try:
            data = os.read(fd, 4096)
        except OSError:
            break
        if not data:
            break
        output += data
        if not sent and b"assword" in output:
            os.write(fd, password.encode() + b"\n")
            sent = True
    else:
        wpid, status = os.waitpid(pid, os.WNOHANG)
        if wpid == pid:
            break
try:
    os.waitpid(pid, os.WNOHANG)
except ChildProcessError:
    pass
sys.stdout.write(output.decode(errors="replace"))
