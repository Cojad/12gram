#!/usr/bin/env python3
"""Copies build-system/fake-codesigning to <destination> with provisioning profiles that have not expired: rules_apple
refuses an expired one, and the repository's run out every year. Nothing checks who signed a fake profile, so a
throwaway certificate signs them; the app is still signed with the fake certificate they name.
Usage: refresh-fake-profiles.py <destination>   (from the repository root)"""
import datetime
import glob
import plistlib
import shutil
import subprocess
import sys
import tempfile

destination = sys.argv[1]
shutil.copytree('build-system/fake-codesigning', destination)
with tempfile.TemporaryDirectory() as temp:
    key, cert, plist = temp + '/key.pem', temp + '/cert.pem', temp + '/profile.plist'
    subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '30', '-subj', '/CN=Fake profile',
                    '-keyout', key, '-out', cert], check=True, stderr=subprocess.DEVNULL)
    for path in sorted(glob.glob(destination + '/profiles/*.mobileprovision')):
        data = subprocess.run(['openssl', 'smime', '-inform', 'der', '-verify', '-noverify', '-in', path], check=True,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout
        profile = plistlib.loads(data)
        now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
        profile['CreationDate'], profile['ExpirationDate'] = now, now + datetime.timedelta(days=365)
        profile.pop('DER-Encoded-Profile', None)
        with open(plist, 'wb') as file:
            plistlib.dump(profile, file)
        subprocess.run(['openssl', 'smime', '-sign', '-binary', '-nodetach', '-outform', 'der', '-signer', cert, '-inkey', key,
                        '-in', plist, '-out', path], check=True)
        print(path.rsplit('/', 1)[1], 'valid until', profile['ExpirationDate'])
