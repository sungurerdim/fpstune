# NvApiDriverSettings.h (pinned copy)

`NvApiDriverSettings.h` in this folder is an unchanged copy of NVIDIA's public header:
the names, ids, values and defaults of the driver settings (DRS) that NVAPI reads and writes.

- Repository: https://github.com/NVIDIA/nvapi
- Commit: `51e5aae4bc40c3ccd3fb7d4dfd94256e7bfc496e` (head of `main` on 2026-12-02)
- File: https://github.com/NVIDIA/nvapi/blob/51e5aae4bc40c3ccd3fb7d4dfd94256e7bfc496e/NvApiDriverSettings.h
- SHA-256: `95ffda903832840343a81189e052a0756774bd92e4b37f2dc49598d493f951d4` (LF line endings, as served)
- Licence: MIT; the header carries its own notice (Copyright NVIDIA Corporation and
  affiliates), kept as shipped.

Why it is here (unit N4 of #129): `runtime/tests/VendorNvidia.Tests.ps1` checks that every
setting id, value and default a row under `tweaks/` gives to the functions of
`runtime/Nvidia.ps1` exists in this header. An id that is not in it ships as a manual row
or not at all. The file is test data: it is not part of the bundle.

To move the pin: replace the file with the one at a newer commit, update the commit, the
link and the hash above, and run the test. Never edit the header by hand.

The function ids and the `NVDRS_SETTING_V1` layout in `runtime/Nvidia.ps1` were read from
`nvapi_interface.h`, `nvapi.h` and `nvapi_lite_common.h` at the same commit; those files
are not copied here.
