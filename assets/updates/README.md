# SC-1 update package

The SC-1 software update that this app can send to an SC-1 over Bluetooth is the file

    assets/updates/sc1-update.zip

Put it here and build the app again (Utilities > SC-1 software update).

The ZIP holds the controller (authenticav-controller: `app/` and `requirements.txt` of one commit). It
is built and signed with `tools/make_firmware.py` in the `sc-1-updater-installer` project (see its
docs/SC1-Update.md). The app only carries it: the SC-1 checks the signature and refuses a file that
Authentic AV did not sign. The signing key never goes in this repository.

The SC-1 must already have the updater installed (its install.sh): that is what receives this file
over Bluetooth. A new SC-1 has no controller; this ZIP is what installs it.
