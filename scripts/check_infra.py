"""Checks the .infra/ folder of a service: only modules from mdg-infra-terraform-modules, nothing else.

.infra/ runs with the deploy role, also on pull requests, so it must not be able to run
commands or read files from the runner.
"""

import pathlib
import re
import sys

import hcl2

ALLOWED = {"module", "variable", "output", "locals"}
SOURCE = re.compile(
    r"git::https://github\.com/mitdo-garden/mdg-infra-terraform-modules\.git//[a-z0-9-]+\?ref=(v\d+\.\d+\.\d+|\$\{var\.modules_version\})"
)
VERSION = re.compile(r"v\d+\.\d+\.\d+")
FILE_FUNCTIONS = re.compile(r"\b(file\w*|templatefile)\s*\(")


def check(root):
    errors = []
    for path in sorted(root.rglob("*")):
        name = path.relative_to(root)
        if path.is_symlink():
            errors.append(f"{name}: links are not allowed")
        elif path.is_dir():
            errors.append(f"{name}: folders are not allowed")
        elif name.name == "platform.tf":
            continue  # replaced by the platform's own copy
        elif path.suffix != ".tf":
            errors.append(f"{name}: only .tf files are allowed")
        else:
            errors += check_file(name, path.read_text())
    return errors


def check_file(name, text):
    found = FILE_FUNCTIONS.search(text)
    if found:
        return [f"{name}: {found.group(1)}() is not allowed"]
    try:
        blocks = hcl2.loads(text)
    except Exception as error:
        return [f"{name}: cannot be read: {str(error).splitlines()[0]}"]

    errors = [
        f'{name}: "{kind}" is not allowed, use a module'
        for kind in blocks
        if kind not in ALLOWED and not kind.startswith("__")
    ]
    # may be used in a source, so it must be a released version too, not a branch
    for variable in blocks.get("variable", []):
        for label, body in variable.items():
            if label.strip('"') == "modules_version":
                version = str(body.get("default", "")).strip('"')
                if not VERSION.fullmatch(version):
                    errors.append(f"{name}: modules_version: default must be a version like v1.2.3, not {version}")
    for module in blocks.get("module", []):
        for label, body in module.items():
            source = str(body.get("source", "")).strip('"')
            if not SOURCE.fullmatch(source):
                errors.append(f"{name}: module {label}: source must be mdg-infra-terraform-modules with a version, not {source}")
    return errors


if __name__ == "__main__":
    problems = check(pathlib.Path(sys.argv[1]))
    for problem in problems:
        print(f"::error::.infra/{problem}")
    sys.exit(1 if problems else 0)
