"""Inspect the exact unsigned archive uploaded for sideloading."""
from pathlib import Path
import os, re, hashlib, io, plistlib, struct, sys, wave, zipfile

path = Path(sys.argv[1])
with zipfile.ZipFile(path) as archive:
    assert archive.testzip() is None
    root = 'Payload/Finnera.app/'
    def read(name):
        data = archive.read(root + name)
        assert data, name
        return data
    assert all(name.startswith("Payload/") and ".." not in Path(name).parts for name in archive.namelist())
    assert [name for name in archive.namelist() if name.endswith(".app/Info.plist")] == [root + "Info.plist"]
    revision = read("Revision.txt").decode().strip()
    assert re.fullmatch(r"[a-f0-9]{40}", revision)
    if os.getenv("GITHUB_SHA"):
        assert revision == os.environ["GITHUB_SHA"]
    privacy = plistlib.loads(read("PrivacyInfo.xcprivacy"))
    assert privacy["NSPrivacyTracking"] is False
    print("Commit verified:", revision)
    info = plistlib.loads(read('Info.plist'))
    assert info['CFBundleIdentifier'] == 'com.sleepy177.finnera'
    assert info['MinimumOSVersion'] == '17.0' and info['UIDeviceFamily'] == [1]
    assert info['CFBundleSupportedPlatforms'] == ['iPhoneOS']
    assert info['CFBundleIcons']['CFBundlePrimaryIcon']['CFBundleIconName'] == 'AppIcon'
    for key in ('Camera', 'Microphone', 'PhotoLibrary', 'PhotoLibraryAdd', 'LocationWhenInUse'):
        assert info['NS' + key + 'UsageDescription']
    icon = read('AppIcon60x60@2x.png')
    # Apple PNGs can start with a CgBI chunk before IHDR.
    assert icon.startswith(b'\x89PNG\r\n\x1a\n')
    offset = 8
    while icon[offset+4:offset+8] == b'CgBI':
        offset += 12 + struct.unpack_from('>I', icon, offset)[0]
    assert icon[offset+4:offset+8] == b'IHDR'
    assert struct.unpack_from('>II', icon, offset+8) == (120, 120)
    assert len(read('Assets.car')) > 1024
    binary = read(info['CFBundleExecutable'])
    assert struct.unpack_from('<II', binary) == (0xfeedfacf, 0x0100000c)
    assert root + '_CodeSignature/CodeResources' not in archive.namelist()
    for lang in ['en', 'zh-Hans']:
        for table in ['Localizable', 'InfoPlist']:
            read(f'{lang}.lproj/{table}.strings')
    for name in ['Compact.wav', 'Film.wav', 'Panorama.wav']:
        audio = read(name)
        assert audio == (Path('Sources/Sounds') / name).read_bytes()
        with wave.open(io.BytesIO(audio)) as sound:
            assert sound.getnchannels() == 1 and sound.getframerate() == 44100
            print(name, round(sound.getnframes()/44100, 2))
    print('Verified device IPA:', info['DTSDKName'], 'arm64', info['MinimumOSVersion'], hashlib.sha256(path.read_bytes()).hexdigest())
