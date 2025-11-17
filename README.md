# ddns-updater

A tool to update Dynamic DNS entries. It uses UPNP to get current external IP from modem and update DNS entry on provider. Currently supports Cloudflare.

## Building for Raspberry PI Zero

Use the following commands to generate a tar file that can be extracted on a Raspberry PI Zero:

```bash
$ DESTDIR=release zig build -p "/" --prefix-exe-dir 'usr/bin' -Dtarget=arm-linux-gnueabihf -Dcpu=arm1176jzf_s -Dconfig-dir='etc' -Dservice-dir='usr/lib/systemd/system' -Doptimize=ReleaseFast
$ tar cJf ddns-updater.tar.xz release/
```

That will generate a `ddns-updater.tar.xz`. It can then be extracted - to install -on a Raspberry PI Zero using Raspbian:

```bash
# tar xf ddns-updater.tar.xz --strip-components=1 -C /
```

That will create a systemd `.service` file that can be used to run it as a service:

```bash
# systemctl enable ddns-updater.service
# systemctl start ddns-updater.service
```

Don't forget to update `/etc/ddns-config.json` with domain, zone and token to update on Cloudflare.
