from pathlib import Path
import os, re

found = []
for app in sorted(set(p.resolve() for p in Path('/Applications').glob('Xcode*.app'))):
    developer = app / 'Contents/Developer'
    for sdk in (developer / 'Platforms/iPhoneOS.platform/Developer/SDKs').glob('iPhoneOS*.sdk'):
        match = re.fullmatch(r'iPhoneOS([0-9.]+)\.sdk', sdk.name)
        if match:
            print(app, match[1])
            found.append((tuple(map(int, match[1].split('.'))), developer))
if found:
    version, developer = max(found)
    with open(os.environ['GITHUB_ENV'], 'a') as f:
        print('DEVELOPER_DIR=' + str(developer), file=f)
    if version < (27,1):
        print('::warning::No 27.1+ SDK installed. Compatibility validation only.')
