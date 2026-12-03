# Synology Wake

A macOS menu bar utility for signing in to a Synology DiskStation and waking it over the local network. It runs without a Dock icon.

## Run on a Mac

Use macOS 14 or later and the Xcode command line tools with Swift 6 or later. To build with native menu bar support on macOS 27, use the macOS 27 SDK. From the checkout, run:

```sh
./script/build_and_run.sh
```

Open the external drive icon in the menu bar. The script stages the app at `dist/SynologyWake.app`.

## Connect and wake

- **Allow Local Network access.** On macOS 15 or later, open the Synology Wake menu and allow access when macOS asks. DSM setup stays available while the app checks broadcast access. If you previously declined, enable Synology Wake in **System Settings → Privacy & Security → Local Network**, then open the menu again or click **Check Again**.
- **Sign in to DSM.** Enter the DiskStation IP or a DSM HTTPS URL. The login fields appear once the configured DSM port responds and any IP address verification finishes. For a bare IP, the app checks DSM's default HTTPS port, `5001`, and fills in a verified login URL. It can discover a hostname from the DSM certificate when HTTPS verifies at that hostname and it connects directly to the entered IP. If verification fails, enter the trusted DSM HTTPS URL or retry the check. After sign-in, the app saves the password to macOS Keychain for that server and account. It fills the password in the next time that server and account are selected. The DSM address and account name are saved in app settings. One-time codes and DSM sessions stay in memory.
- **Check whether the DiskStation is online.** The app checks the configured DSM port every 15 seconds while its menu is open. When the port responds, the app shows **Online** and hides **Wake DiskStation**.
- **Sign out of DSM.** Open the **Signed in** pill’s menu and choose **Sign Out** to return to the setup controls.
- **Send a link to Download Station.** While signed in, copy a download link and click **Paste** to submit it. To set the destination for future links, choose **Signed in → Default Download Folder…**, enter a DSM shared folder or subfolder, and click **Save**. A blank folder uses Download Station’s own default. The app checks its tracked downloads every 60 seconds, including when the popup is closed. It removes finished queue entries and keeps the downloaded files. Torrents that are still seeding stay in the queue. Tracking resumes when you sign back in to the same DiskStation account.
- **Wake the DiskStation.** Enable Wake-on-LAN for the wired LAN port in DSM under **Control Panel → Hardware & Power → General**, if your model supports it. Open **Set up Wake on LAN** and enter that port’s MAC address. Keep **Broadcast address** on **Automatic** to use the local subnet for the configured DiskStation. **Manual** lets you supply a broadcast address and retains any previously saved value. Keep the NAS connected to power and Ethernet and put your Mac on the same local network.
- Click **Wake DiskStation**, then give the NAS time to start before signing in. Wake-on-LAN works without a DSM session. The app reports when it sends the UDP packet on port 9. With a DSM address configured, the app checks the port for up to two minutes after sending, even if you close the popup. Wake is also available while signed in when the DSM port is unreachable.

## Tests

Run `swift test` to test DSM request handling and Wake-on-LAN packet generation. The core tests also run on Linux with Swift installed. The menu bar app requires macOS.
