# M41 survey report — Camera EEPROM / LSC offline analysis (read-only)

## Scope, inputs, method
- Input: WSL $WORKSPACE/device-backup/backup/persist.img (128 MiB ext4), opened read-only with debugfs (no -w, no mount, no writes). Device not touched.
- Dumped only the 4 camera EEPROM files + their 4 rear_*_camera_eeprom_data.bin / front_camera_eeprom_data.bin mirrors + 4 *_camera_info.bin into WSL /tmp/m41; all analysis done there; temp dir and Termux scripts deleted afterwards.
- Privacy: no calibration values, QR strings, SNs, lens/VCM IDs, or raw dumps are reproduced in this report. Only offsets, sizes, counts, formats, structural ranges and qualitative statistics are recorded.
- Repo state: worktree wt-41 at snapshot b1259ba, zero commits, clean working tree. Because M41 is read-only, notes/camera-lsc.md was NOT written to the repo; this report is the sanitized content intended for that note.

## 0. File identity / mirrors
- Sizes: main 32 767 B, tele 32 767 B, ultrawide 16 383 B, front 8 447 B.
- Mirror mapping verified by SHA-256 equality (byte-identical): rear_camera_eeprom_data.bin = main, rear_second_camera_eeprom_data.bin = ultrawide, rear_third_camera_eeprom_data.bin = tele, front_camera_eeprom_data.bin = front.
- *_camera_info.bin keys match the existing hardware.md table (Lens/VCM IDs private; values intentionally omitted).

## 1. Common EEPROM layout (all four cameras)
- 0x00–0xcf: module header (version/IDs/lens-VCM fields; private QR/module string around 0xb0). Unchanged/unparsed.
- 0xd0–0x524: 10-bit LSC table, 13 rows × 17 columns × 4 channels (see §2).
- 0x525: 0xff page pad; 0x526–0x527: 2-byte block trailer 01 XX (XX varies per camera; meaning unverified, likely checksum/ID — not solved).
- 0x528–0x5ff: 0xff padding (except main, which has a metadata block at 0x530–0x541, see §3).
- Main only: QSC region at 0x2210–0x2e0f (0xc00 B) is present and non-zero, matching DTBO qsc_reg_addr=0x2210 / qsc_data_size=0xc00 (notes/hardware.md:569; DT §3.2).
- Remaining regions are further calibration blocks (see §4).

## 2. 10-bit LSC block — fully decoded format (all four cameras)
Offsets are identical for main/tele/ultrawide/front:
- 13 rows, 17 nodes/row, each node 5 bytes = 4× low-8-bit channel bytes + 1 packed high-2-bit byte. Row = 17×5 = 85 bytes.
- Row starts: 0xd0, 0x125, 0x17a, 0x1d0, 0x225, 0x27a, 0x2d0, 0x325, 0x37a, 0x3d0, 0x425, 0x47a, 0x4d0.
- One 0xff pad byte after every 3 rows at 0x1cf, 0x2cf, 0x3cf, 0x4cf (3 rows = 255 B, padded to 256 B). This explains the previously mysterious "separator/interleaved" bytes in notes/hardware.md:568 — the rows are NOT interleaved with other blocks.
- Corrected packing formula (MSB-first):
  value[c] = node[c] | (((node[4] >> (6 - 2*c)) & 3) << 8)   # c = 0..3
  The formula currently in notes/hardware.md:560-566 uses >> (2*c) (LSB-first). That only matches palindromic high bytes (0x00/0x55/0xaa/0xff) and misdecodes rows in main/tele when byte4 is e.g. 0x6a/0x14, causing asymmetry/jumps. With MSB-first, all 221 nodes decode smoothly and symmetrically in all four cameras.
- Verified properties:
  - All values in 0–1023; row profiles are smooth and horizontally mirrored (mean mirror error ≈0.2–2% of full scale).
  - Vertical profile peaks at row 6 (vertical centre); rows 0 and 12 are darkest; main/tele/ultra/front reach 1023 at the optical centre.
  - The 4 channels are nearly grayscale: per-camera channel means differ by only ≈1–3% (front ≈2%, main ≈1%, tele ≈3%, ultrawide ≈1%). No data-only basis to assign channels to RGGB; row top/bottom and column left/right directions also indistinguishable (data symmetric).
  - Only one 10-bit LSC map exists per EEPROM (whole-file search found no second 10-bit LSC block).
- Sanitized parser sketch (synthetic bytes, not device data):
  def lsc_nodes(buf):
      off = 0xd0
      for r in range(13):
          row = []
          for c in range(17):
              n = buf[off + 5*c : off + 5*c + 5]
              row.append([n[ch] | (((n[4] >> (6 - 2*ch)) & 3) << 8) for ch in range(4)])
          yield row
          off += 85
          if r in (2, 5, 8, 11):
              off += 1   # 0xff page pad

## 3. Secondary 13×17 u16 grids — gain-like inverse shading tables
- Tele/ultrawide/front: block at 0x600 = 3×u16 header (10, 17, 13) (front uses 9, 17, 13) + two 13×17 u16 arrays (442 B each) + trailer 01 XX at 0x97a:
  - grid A at 0x606, grid B at 0x7c0; trailer bytes 01 ec (tele), 01 6e (ultrawide), 01 59 (front).
- Main:
  - metadata block 0x530–0x541: u16 fields (10, 2, 17, 13, 4, 8, 6, 2) + trailer 01 3e; 0xff pad to 0x550.
  - pair A at 0x550 / 0x70a (442 B each), trailer 01 39 at 0x8c4.
  - pair B at 0x940 / 0xafa, trailer 01 ?? at 0xcb4 (run ends 0xcb6).
  - pair C at 0x2fb6 / 0x3170 with header (10, 17, 13) at 0x2fb0, trailer 01 8e at 0x332a.
- Properties:
  - u16 values; minimum ≈256–258 at/near optical centre (row 6, col 8; tele minimum at row 5), max at corners/edges; edge/centre ratios range ≈1.4× (tele) to ≈6.4× (ultrawide).
  - Strongly anti-correlated with the 10-bit LSC per camera (Pearson r ≈ −0.78 … −0.92), i.e. high where raw shading is low. Minimum ≈256 = 1.0 strongly suggests Q8.8 fixed-point LSC gain, but normalisation/consumer semantics are unconfirmed.
  - Two arrays per block are near-identical for main/front (≈0.5–0.7% mean relative diff) but differ for tele (≈13%) and ultrawide (≈24%); possible meaning = two colour channels or two illuminants, not determinable offline.
  - Main pair A and pair B are nearly identical to each other (≈0.45%, likely duplicate/copy), while pair C differs ≈6% from A/B (possibly a second illuminant).
  - No colour-temperature tags or illuminant index found in these blocks/headers.
- Interpretation for braun: geometry matches braun's fixed 17 columns × 13 rows = 221 nodes row-major corner-to-corner (phonewave/services/camera/braun/src/camera.rs:169-171, profile.rs:74-80, isp.rs:132-195). The u16 grids are plausible ready-made gain tables (divide by 256), and the 10-bit block is raw shading. However channel order (RGGB), orientation, illuminant grouping and whether stock uses the 10-bit vs u16 tables remain open — do not generate a device braun/<id>.toml yet.

## 4. Other blocks observed (inventory, semantics not confirmed)
- Small 8×6 u16 grids, header 04 00 08 00 06 00 (48 u16, 6 rows×8 cols, smooth/symmetric): main 0x3330, tele 0xa00, ultrawide 0x97c, front 0xa00.
- Small 6×8 float32 grids, header 0a 00 08 00 06 00: main 0xd30, 0xe00, 0xed0, 0xfa0, 0x3990, 0x3a60 (little-endian); tele 0x6800 (little-endian); ultrawide 0x9e4 (big-endian — confirmed by 6×8 smoothness and trailer framing; module-vendor endianness difference). Front has no such header found.
- Main 98-byte blocks 0x8d0 / 0xcc0: 48 u16 + 01 XX trailer, no header; smooth, semantic unknown (NOT 7×7 calibration; earlier 7×7 guess was misalignment).
- Large unparsed blocks: main 0x1071+, 0x17d0, 0x1bb0, 0x2e20, 0x35a0, 0x3bc0, 0x4900, 0x5000; tele/ultra/front 0xb01+, 0x1300+, 0x1500+, 0x1960+ etc. Likely AWB/AF/PD/MTF/module data; consumer format not found in local vendor OSS (refs/op15-modules has only display drivers; no camera HAL parser).
- 42-byte private text blocks exist (module text/QR); not reproduced.

## 5. Corrections / follow-ups for existing notes
- notes/hardware.md:460 & 560-568: fix packing formula to MSB-first; replace "rows interleaved with other blocks" with "0xff 256-byte page padding after every 3 rows"; note secondary 13×17 u16 grids. Filed as tower.finding (out-of-scope file, not edited here).
- notes/hardware.md:533-543 file table and §3.4 shading note can reference this layout; no device values should be added there.

## 6. Open questions
1. 4-channel order vs RGGB, row/column orientation (symmetric data cannot resolve).
2. Exact semantics of the 13×17 u16 grids (Q8.8 gain hypothesis): two arrays = channels vs illuminants vs duplicate; main's duplicate pair vs distinct pair C; colour-temperature mapping for braun [[shading]] ct.
3. Whether stock HAL consumes the 10-bit LSC, the u16 grids, or both; which table/temperature is active in normal capture.
4. Trailer 01 XX checksum/ID algorithm; header type IDs 9/10 and field meanings.
5. Meaning of 8×6 u16 / float grids and ultrawide big-endian float anomaly; remaining large blocks (AWB/CCM/PD/AF/MTF).
6. Tele/ultrawide pair divergence (13–24%) and main duplicate pair; possible per-module/vendor differences.
7. Confirmation against stock HAL or controlled-light captures before any braun calibration file is generated.
