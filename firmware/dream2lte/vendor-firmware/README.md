# BCM4361 firmware from the phone's own VENDOR partition

Pulled from the Galaxy S8+ (G955F, `dream2lte`) while in TWRP on
2026-12-12, from `/dev/block/sda19` (`/dev/block/by-name/VENDOR`), an
EROFS image mounted read-only at `/mnt/vendor`.  Nothing on the phone
was modified.

| file | what it is |
| --- | --- |
| `bcmdhd_sta.bin_b0` | the station firmware, Broadcom BCM4361 B0, `config_pcie_release_ipa Version: 13.38.63` |
| `bcmdhd_mfg.bin_b0` | the manufacturing/test firmware |
| `bcmdhd_clm.blob` | the CLM (channel/regulatory) blob |
| `nvram.txt` | the board NVRAM the stock driver loads (`DHD_USE_SINGLE_NVRAM_FILE` in Samsung's Makefile; identical to `nvram.txt_a0`) |
| `nvram.txt_*` | the other board revisions, kept for reference; not selected by the stock driver |
| `bcm4361B0_murata.hcd`, `bcm4361B0_semco.hcd` | Bluetooth firmware for the two module vendors (not needed for Wi-Fi) |

`SHA256SUMS.txt` has the hash of every file.

These are proprietary Samsung/Broadcom blobs taken from the user's own
device; they are here so the bring-up does not depend on a download.
They are not redistributed upstream.
