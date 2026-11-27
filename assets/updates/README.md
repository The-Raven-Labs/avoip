# SC-1 update package

The SC-1 software update that this app can send to an SC-1 over Bluetooth is the file

    assets/updates/sc1-update.zip

Put it here and build the app again (Utilities > SC-1 software update).

The ZIP is built and signed with `deploy/make_firmware.py` in the controller repo
(authenticav-controller). The app only carries it: the SC-1 checks the signature and refuses
a file that Authentic AV did not sign. The signing key never goes in this repository.
