# Netwatch.AI Agent Installer

A single-command installer for the **Netwatch.AI** monitoring agent (a whitelabeled Zabbix agent). It auto-detects your Linux distribution and version, downloads the matching package, installs it, configures the agent, and enables the service — all in one step.

```
    ________
   /  ____  \       _   _      _                 _       _          _    ___
  /  /    \  \     | \ | | ___| |___      ____ _| |_ ___| |__      / \  |_ _|
 |  |      |  |    |  \| |/ _ \ __\ \ /\ / / _` | __/ __| '_ \    / _ \  | |
  \  \____/  /     | |\  |  __/ |_ \ V  V / (_| | || (__| | | |_ / ___ \ | |
   \________/      |_| \_|\___|\__| \_/\_/ \__,_|\__\___|_| |_(_)_/   \_\___|
```

---

## Quick install

Run **one** of the following. The installer needs root, so it is piped into `sudo bash`:

**Using curl**

```bash
curl -fsSL https://raw.githubusercontent.com/TheParadox20/netwatch_agents/main/install.sh | sudo bash
```

**Using wget**

```bash
wget -qO- https://raw.githubusercontent.com/TheParadox20/netwatch_agents/main/install.sh | sudo bash
```

That's it — the agent will be installed, configured with the defaults, enabled, and started.

---

## Install with options

Pass options through to the script after `-s --`. Anything you don't set falls back to a sensible default.

```bash
curl -fsSL https://raw.githubusercontent.com/TheParadox20/netwatch_agents/main/install.sh \
  | sudo bash -s -- --server monitor.mycompany.com --hostname web-01
```

```bash
wget -qO- https://raw.githubusercontent.com/TheParadox20/netwatch_agents/main/install.sh \
  | sudo bash -s -- --proxy proxy.mycompany.com
```

| Option | Description | Default |
| --- | --- | --- |
| `--server <host>` | Netwatch.AI server the agent reports to. | Built-in default server |
| `--proxy <host>` | Route through a Netwatch.AI proxy instead of talking to the server directly. | None (connects to the server) |
| `--hostname <name>` | Identity this host registers under. | The machine's own hostname |
| `-h`, `--help` | Print usage and exit. | — |

> If `--proxy` is supplied, the agent connects to the proxy; otherwise it connects to `--server`.

---

## What it does

1. **Detects the OS** — reads `/etc/os-release` to determine the distribution, version, and architecture.
2. **Selects the package** — maps the distro/version to the correct agent build.
3. **Downloads** the package into the current directory (via `curl` or `wget`, whichever is present).
4. **Installs** it with the native package manager (`dnf`/`yum`, `apt`, or `zypper`).
5. **Configures** `/etc/netwatch/netwatch_agent.conf` with your server/proxy and hostname.
6. **Enables and starts** the `netwatch-agent` service.
7. **Cleans up** the downloaded package on success.

Everything is printed as it happens, and anything that goes wrong is recorded in `/var/log/netwatch_install/errors.log`.

---

## Supported distributions

The agent is packaged for `x86_64` across the major enterprise Linux families that Zabbix supports:

- **RHEL family** — RHEL, Rocky, AlmaLinux, Oracle Linux, CentOS, Amazon Linux, Fedora
- **Debian family** — Debian, Ubuntu, and derivatives
- **SUSE family** — SLES / openSUSE

If your distro/version isn't wired up yet, the installer stops cleanly and tells you.

---

## Manual install

If you'd rather review the script before running it (recommended for any `curl | bash` installer):

```bash
curl -fsSLO https://raw.githubusercontent.com/TheParadox20/netwatch_agents/main/install.sh
less install.sh          # review it
chmod +x install.sh
sudo ./install.sh --server monitor.mycompany.com
```

---

## Verifying the service

```bash
systemctl status netwatch-agent --no-pager
```

## Troubleshooting

If installation fails, check the log:

```bash
cat /var/log/netwatch_install/errors.log
```

Common causes: the machine can't reach the download host, the distro/version isn't supported, or the agent couldn't reach the configured server/proxy.

---

## License

See [LICENSE](LICENSE).
