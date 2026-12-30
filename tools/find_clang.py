"""Resolve the native x64 VS Clang driver without permanent PATH edits."""
import os, shutil, subprocess
from pathlib import Path

def clang():
    if os.name!='nt':
        return shutil.which('clang++')
    env=os.environ
    # Prefer the user's chosen PATH, then a same-drive x64 toolchain.
    driver=shutil.which('clang-cl')
    if driver and 'arm64' not in Path(driver).as_posix().lower().split('/'):
        return driver
    roots=[]
    finder=Path(env.get('ProgramFiles(x86)',r'C:\Program Files (x86)'))/'Microsoft Visual Studio/Installer/vswhere.exe'
    if finder.is_file():
        lines=subprocess.check_output([str(finder),'-products','*','-utf8','-property','installationPath'],encoding='utf-8-sig')
        roots.extend(Path(p)/'VC' for p in lines.splitlines() if p.strip())
    if env.get('VCINSTALLDIR'): roots.append(Path(env['VCINSTALLDIR']))
    if env.get('VSINSTALLDIR'): roots.append(Path(env['VSINSTALLDIR'])/'VC')
    roots.sort(key=lambda root:root.drive.lower()!=Path.cwd().drive.lower())
    for rel in ['Tools/Llvm/x64/bin/clang-cl.exe','Tools/Llvm/bin/clang-cl.exe']:
        for root in roots:
            if (root/rel).is_file(): return str(root/rel)
    return None
