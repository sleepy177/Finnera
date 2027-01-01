from pathlib import Path
import os, subprocess

found = []
for app in sorted(set(p.resolve() for p in Path('/Applications').glob('Xcode*.app'))):
    env = dict(os.environ, DEVELOPER_DIR=str(app/'Contents/Developer'))
    result = subprocess.run(['xcrun','--sdk','iphoneos','--show-sdk-version'], env=env, capture_output=True, text=True)
    if result.returncode == 0:
        print(app, result.stdout.strip())
        found.append((tuple(map(int, result.stdout.strip().split('.'))), env['DEVELOPER_DIR']))
version, developer = max(found)
with open(os.environ['GITHUB_ENV'], 'a') as f:
    print('DEVELOPER_DIR=' + developer, file=f)
if version < (27,1):
    print('::warning::No 27.1+ SDK installed. Compatibility validation only.')
