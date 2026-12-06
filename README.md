# Mindrr

A lightweight, keyboard-first native macOS mind mapping app.

## Build

Install Xcode and XcodeGen, then run:

```sh
./scripts/generate.sh
open Mindrr.xcodeproj
```

Build and run the Mindrr scheme. Run `./scripts/verify.sh` for the project's test and build checks.

## Local automation

Enable AI access in Settings, select a shared folder, and copy the MCP configuration to a compatible stdio client. The service can list, read, create, and append topics to saved mind maps. Access can be disabled in Settings.

## License

GNU General Public License v3.0 only. See [LICENSE](LICENSE).
