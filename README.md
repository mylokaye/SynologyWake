# Synology Wake

A macOS menu bar utility for signing in to a Synology DiskStation and waking it over the local network. It runs without a Dock icon.

## Run on a Mac

Use macOS 14 or later with the Xcode command line tools installed. From the checkout, run:

```sh
./script/build_and_run.sh
```

Open the external drive icon in the menu bar. The script stages the app at `dist/SynologyWake.app`.

## Connect and wake

- **Allow Local Network access.** On macOS 15 or later, open the Synology Wake menu and allow access when macOS asks. The address fields appear once access is available. If you previously declined, enable Synology Wake in **System Settings → Privacy & Security → Local Network**, then open the menu again or click **Check Again**.
- **Sign in to DSM.** Enter the DSM HTTPS address, for example `https://nas.example.net:5001`, your account name, and your password. Enter a one-time code if your account requires one. The address should match a certificate trusted by macOS. The app saves the address and account name. The password, one-time code, and DSM session stay in memory.
- **Wake the DiskStation.** Enable Wake-on-LAN for the wired LAN port in DSM under **Control Panel → Hardware & Power → General**, if your model supports it. Enter that port’s MAC address. Leave the broadcast address at `255.255.255.255` or enter your subnet’s broadcast address, such as `192.168.1.255` on a `192.168.1.0/24` network. Keep the NAS connected to power and Ethernet and put your Mac on the same local network.
- Click **Wake DiskStation**, then give the NAS time to start before signing in. Wake-on-LAN works without a DSM session. The app reports when it sends the UDP packet on port 9. Check DSM sign-in to confirm the DiskStation is responding.

## Tests

Run `swift test` to test DSM request handling and Wake-on-LAN packet generation. The core tests also run on Linux with Swift installed. The menu bar app requires macOS.
