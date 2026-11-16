# FT-B RESULT: Combined Release 8.18.16 — OVERALL FAIL (STOP before any deploy YES)

Filed by Field Tester, Sun 15 Nov 2026, ~9:40 AM ET. Requested by Chief of Staff.

## BLUF
Eric's founder run on 14 Nov 2026 FAILED. The USB Microscope Scanner opened the phone camera
instead of the microscope (P0). The microscope agent was also not detected until Eric reinstalled it.
OC-4 of COS_PREDEPLOY_RESCORE_COMBINED_20261112.md = FAIL, so the release is a STOP before any deploy YES.

## Setup
- Build: 8.18.16 / 81819, tip f684c3cf, main.dart.js SHA-256 f9b5b2f8…3d
- Where: EDS_Laptop, served from C:\Users\ericd\Documents\Numista-Release-8.18.16\ on localhost:8080
- Account: grokbot@numista.ai. Coin: 1967 quarter.
- Script: FT-B_SCRIPT_COMBINED_8.18.16_EDS_LAPTOP_20261112.md (SHA 99c8a3bf…9f)
- Source: Eric's notes at C:\Users\ericd\Documents\MyVertexProject\1 NUMISTA.AI\BETA TEST\MY TESTING\14 NOV 2026\Microscope Beta Test,
  as relayed by Chief of Staff (t2805u and follow-up). FT could not open the folder itself because the laptop was offline.

## Results
| Step | Item | Result |
|---|---|---|
| 1-3 | Getting in, version, What's New | PASS (per Eric) |
| 4-5 | Green microscope pill, setting toggle | FAIL. No pill and the setting was off. It worked only after Eric re-downloaded NumistaAgentSetup.exe |
| 6 | (per script) | PASS (per Eric) |
| 7 | USB Microscope Scanner opens microscope | **FAIL (P0)**. It opened the phone camera. A refresh showed nothing. Eric's note: "I STOPPED HERE" |
| 8-33 | Real scan and save, AI grade label, Inter font at Very large, My Collection, details, melt, honest blanks, console | NOT RUN |

FT-A items 1-16 that map past step 7 are also NOT RUN.

## Defects
1. **P0:** The camera picker defaults to the wrong device, so the phone camera opens instead of the USB microscope. The fix needs to auto-select the microscope or let the user pick the device.
2. **P1:** The microscope agent was not detected on first run. Either the installed agent was stale or the detection failed. A reinstall fixed it.
3. **P1, environment:** The public NumistaAgentSetup.exe installer link was quarantined and now returns 404. Monday's retry needs a working installer path.

## Test data
No grokbot test coin was saved because the run stopped before scan and save, so there is no doc ID to clean up.

## Next
Chief of Staff is sending the defects to Code Writing as a plan-only request. After a fixed build is staged and PREVIEW_READY, FT will update the FT-B script and rerun it. Live/main stays OFF.
