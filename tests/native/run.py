#!/usr/bin/env python3
"""Use an existing Noctalia build to test the real plugin host, without a display.

Run inside Noctalia's development shell. Both compilation and execution write only
to a temporary directory. No Noctalia build targets or user configs are changed.
"""
import argparse
import json
from pathlib import Path
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path)
    parser.add_argument("catalogue", type=Path)
    parser.add_argument("--worker-only", action="store_true")
    args = parser.parse_args()
    build = args.build.resolve()
    commands = json.loads((build / "compile_commands.json").read_text())
    recipe = next(c for c in commands if c["file"].endswith("tests/plugin_process_test.cpp"))
    lines = (build / "build.ninja").read_text().splitlines()
    link = next(lines[i + 1].split(" = ", 1)[1] for i, line in enumerate(lines)
                if line.startswith("build plugin_process_test:"))
    with tempfile.TemporaryDirectory(prefix="umbriel-catalogue-tests-") as directory:
        temp = Path(directory)
        command = shlex.split(recipe["command"])
        for i, value in enumerate(command):
            if value.endswith("tests/plugin_process_test.cpp"):
                command[i] = str(ROOT / "tests/native/runner.cpp")
            elif value.endswith("tests_plugin_process_test.cpp.o"):
                command[i] = str(temp / "runner.o")
            elif value.endswith("tests_plugin_process_test.cpp.o.d"):
                command[i] = str(temp / "runner.o.d")
        subprocess.run(command, cwd=build, check=True)
        subprocess.run([command[0], "-o", str(temp / "runner"), str(temp / "runner.o"),
                        *shlex.split(link)], cwd=build, check=True)
        run = [str(temp / "runner"), str(ROOT), str(args.catalogue.resolve())]
        if args.worker_only:
            run.append("worker-only")
        subprocess.run(run, check=True)


if __name__ == "__main__":
    main()
