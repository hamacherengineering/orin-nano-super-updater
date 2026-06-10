# Contributing

This repository intentionally stays small: one helper script plus documentation.

Before opening a pull request:

1. Keep changes scoped to the Jetson Orin Nano Super update flow.
2. Prefer official NVIDIA documentation as the source for behavior and warnings.
3. Run:

   ```bash
   bash -n scripts/enable_jetson_orin_nano_super.sh
   ```

4. If you change bootloader or firmware behavior, document the tested Jetson Linux release and hardware module ID.

Do not add logs, device backups, screenshots with serial numbers, or local credentials.
