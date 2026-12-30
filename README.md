# ax3600-builder

Builds OpenWrt images for the Xiaomi AX3600 (`qualcommax/ipq807x`) from
**upstream [openwrt/openwrt](https://github.com/openwrt/openwrt)** and publishes
them as GitHub releases.

| Branch | Contents |
| --- | --- |
| `master` | Upstream build (this branch) |
| `nss-legacy` | Frozen copy of the previous qosmio/openwrt-ipq NSS build |

## What changed compared to the NSS build

- **Source**: `openwrt/openwrt` (`main`) instead of `qosmio/openwrt-ipq`
  (`main-nss`, unmaintained since 2026-06).
- **Offload**: wired routing/NAT/PPPoE/VLAN is offloaded by the in-tree
  `qca_ppe`/`qca_edma` drivers; the NSS firmware, `qca-nss-dp`, `qca-ssdk`,
  ECM and the NSS SQM scripts are gone.
- **Config**: the 300 KB `.full_config` from the NSS tree is replaced by the
  small seed [`configs/ax3600.config`](configs/ax3600.config). CI copies it to
  `.config` and runs `make defconfig`, so dependencies and renamed symbols are
  resolved by the build system itself. A verify step then fails the build if a
  critical package (LuCI, hickory-dns, odhcpd, OpenSSH, wpad-openssl,
  WireGuard) silently disappeared.
- **Radio**: the unused QCA9889 (ath10k) radio is disabled by
  [`scripts/disable-ath10k-ax3600.sh`](scripts/disable-ath10k-ax3600.sh),
  which appends a `&pcie0 { status = "disabled"; }` override and strips
  `ath10k-ct` from the device profile. A patch is no longer needed, so this
  keeps working when upstream reshapes the DTS.
- **ath11k 内存**: each RXDMA ring gets its own `page_frag_cache`, ported from
  [openwrt/openwrt#24254](https://github.com/openwrt/openwrt/pull/24254) into
  [`patches/ath11k/`](patches/ath11k/) — the shared per-CPU page-frag cache
  could retain sparsely used pages under sustained traffic. Provenance,
  numbering and the daily upstream check are documented in
  [`patches/ath11k/UPSTREAM.md`](patches/ath11k/UPSTREAM.md).
- **Firewall**: `flow_offloading` and `flow_offloading_hw` are enabled in
  [`files/etc/uci-defaults/90-uci-settings`](files/etc/uci-defaults/90-uci-settings);
  without the hardware switch the PPE flow table is never programmed.
- **DNS/DHCP**: unchanged — hickory-dns (feed `hickory_dns`) for DNS, odhcpd
  for DHCPv4/DHCPv6/RA, dnsmasq disabled.
- **Feeds**: only the `hickory_dns` custom feed is added on top of the
  upstream feeds; `qosmio/packages-extra` and `sqm-scripts-nss` are gone.

## Build

The workflow runs on GitHub Actions (`Build AX3600 (upstream)`):

1. Fork this repository and enable Actions.
2. Run **Actions → Build AX3600 (upstream) → Run workflow**.
   - `openwrt_repository` defaults to `openwrt/openwrt`
   - `branch` defaults to `main`
   - `openwrt_commit` optionally cherry-picks upstream SHAs (comma separated)
3. The job caches `openwrt/dl` and the host/toolchain, builds the images and
   publishes a release tagged `ax3600-<date>-<time>`.

Local static checks (no compiler needed):

```sh
python3 -c 'import yaml,sys; yaml.safe_load(open(".github/workflows/ax3600.yaml"))'
sh -n openwrt.sh
sh -n scripts/disable-ath10k-ax3600.sh
sh -n files/etc/uci-defaults/90-uci-settings
sh -n scripts/zz-local-secrets.example
```

## Notes

- `configs/ax3600.config` is intentionally a *seed*: packages are listed by
  name, and `make defconfig` adds their dependencies. To add a package, add one
  `CONFIG_PACKAGE_<name>=y` line — but check that it still exists upstream, or
  the verify step (for critical ones) will catch it.
- The AX3600 has 1 Gbit ports: the PPE offload is mostly about CPU headroom,
  not peak throughput. Wi-Fi frames still cross the host CPU (ath11k has no
  PPE path), so bridged NAS↔wireless traffic is CPU-bound.
- [`scripts/flash-ax3600.ps1`](scripts/flash-ax3600.ps1) is a Windows
  PowerShell helper that uploads a clean firmware image and a local config
  package (either a `.tar.gz`/`.tgz` archive or a local overlay directory
  containing `etc/uci-defaults/zz-*`) to `/tmp/` and runs `sysupgrade -v -f`.
  [`scripts/zz-local-secrets.example`](scripts/zz-local-secrets.example) is a
  sanitized template for `etc/uci-defaults/zz-local-secrets` (kept outside
  `files/` so it is never baked into the image).
