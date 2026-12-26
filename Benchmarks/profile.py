"""Sample child process activity outside the reported trials."""
import subprocess
import time
import tempfile
from pathlib import Path
from collections import Counter
from campaign import commands, root
import shutil
import os

for tool in commands:
    with tempfile.TemporaryDirectory(dir=root) as temp:
        folder = Path(temp)
        project = folder / 'Fixture'
        shutil.copytree(root / 'Fixture', project, ignore=shutil.ignore_patterns('.build'))
        env = dict(os.environ, TMPDIR=temp)
        binary = str(root / 'tools' / tool.removesuffix('-wide'))
        if tool == 'muter':
            subprocess.run([binary, 'init'], cwd=project, env=env, check=True)
        proc = subprocess.Popen([binary] + commands[tool], cwd=project, env=env,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        counts = Counter()
        while proc.poll() is None:
            table = subprocess.check_output(['ps', '-ax', '-o', 'pid=,ppid=,comm='], text=True)
            children = {proc.pid}
            tasks = [row.split(None, 2) for row in table.splitlines()]
            tasks = [(int(pid), int(ppid), Path(cmd).name) for pid, ppid, cmd in tasks]
            while True:
                more = {pid for pid, ppid, _ in tasks if ppid in children} - children
                if not more:
                    break
                children.update(more)
            names = {cmd for pid, _, cmd in tasks if pid in children}
            counts.update(names)
            counts['total'] += 1
            time.sleep(0.12)
        print(tool, proc.returncode, counts, flush=True)
