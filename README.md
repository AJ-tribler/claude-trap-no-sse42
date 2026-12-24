# claude-trap-no-sse42

Runs the current native Claude Code (2.1.113+, built with Bun) on Windows PCs whose CPU has no SSE4.2/POPCNT,
e.g. Core 2 / Penryn, Harpertown Xeons. Works for the terminal and for the Code -> Local tab in the Claude desktop app.

Unofficial, not affiliated with Anthropic. Use at your own risk.

**Used this before December 2026?** Claude Code 2.1.336 and newer need the current source, and in the desktop app
replacing `claude.exe` no longer works because the app puts the original back. Pull this repo again and run
`install.ps1` (desktop app) or `build.cmd` (terminal only). The installer cleans up after the old scripts.

Without it you get:

    error: this CPU is missing SSE4.2 support, which Bun requires.

Until now the options were staying on 2.1.112 (last JS-only version, too old for newer models) or running everything
under Intel SDE, which works but is painfully slow. This runs the binary natively and only emulates the few
instructions the CPU doesn't have.

Numbers from my machine (2x Xeon E5450, Claude Code 2.1.328):

| | Intel SDE | claude-trap |
|---|---|---|
| `claude --version` | ~35 s | 0.3 s |
| one `claude -p` request | > 60 s | ~7 s |
| RAM | ~4.6 GB | ~250 MB |

## How it works

claude-trap.exe starts the real claude.exe as a debugger and:

- finds Bun's SSE4.2 startup check and NOPs the jump to the error, in memory only (the exe on disk is not touched).
  The location is found automatically, so it should survive updates. Result is cached in `%LOCALAPPDATA%\claude-trap\`.
- sets `SIMDUTF_FORCE_IMPLEMENTATION=westmere`. On these CPUs simdutf otherwise picks no implementation at all and
  returns empty strings, and Bun dies with `error: EISDIR reading ""`.
- catches illegal instruction faults and emulates POPCNT, PCMPESTRI/PCMPESTRM/PCMPISTRI/PCMPISTRM, PCMPGTQ and CRC32.
- patches hot POPCNT reg,reg sites to jump to a small native popcount routine, so they stop faulting.

In the desktop app, Windows itself starts claude-trap in place of the app's copy of Claude Code, through
[Image File Execution Options](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/xperf/image-file-execution-options)
entries limited to the full paths of those files. The files stay original.

The JIT and things like BoringSSL check CPUID themselves, so only ahead-of-time compiled code needs this.

## Requirements

- Windows 10/11 x64. .NET Framework 4.x is part of Windows, build.cmd uses its csc.exe.
- Git for Windows (Claude Code on Windows needs git-bash).
- For the desktop app: open the Code tab once before installing, even if it shows the SSE4.2 error.
  That is when the app downloads its own copy of Claude Code.

- For the desktop app: administrator rights, once, during installation.

Tested only on Penryn (Xeon E5450), Windows 10 19044, Claude Code 2.1.328, 2.1.354 and 2.1.358.

## Install

There are no prebuilt binaries here on purpose, everything is built on your PC from the source.

### Desktop app

As your normal user (Windows asks for administrator rights once):

    powershell -ExecutionPolicy Bypass -File install.ps1
    powershell -ExecutionPolicy Bypass -File test.ps1

Then start a new Code session. No need to close the app. The installer

- builds `claude-trap.exe` and puts it in `C:\Program Files\claude-trap`,
- adds a registry entry for each Claude Code version the app has downloaded, under
  `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\claude.exe`,
- registers the scheduled task `claude-trap`, which adds entries for new versions and removes those of deleted ones.
  It runs as SYSTEM, because only administrators can write there. It accepts only files in the app's `claude-code`
  folders with a valid Anthropic signature. Log: `C:\Program Files\claude-trap\ifeo.log`.

If you don't want a SYSTEM task, use `install.ps1 -NoTask` and run it again after every Claude Code update.

Undo:

    powershell -ExecutionPolicy Bypass -File install.ps1 -Uninstall

### Terminal

Run `build.cmd`, get the native binary:

    npm pack @anthropic-ai/claude-code-win32-x64
    tar -xf anthropic-ai-claude-code-win32-x64-*.tgz

and make a `claude-native.cmd` somewhere on PATH:

    @echo off
    set DISABLE_AUTOUPDATER=1
    set CLAUDE_TRAP_REAL=C:\path\to\package\claude.exe
    "C:\path\to\claude-trap.exe" %*

## Settings

Environment variables, or `key=value` lines in `claude-trap.ini` next to the exe or in `%LOCALAPPDATA%\claude-trap\`:

- `CLAUDE_TRAP_REAL` / `real` - path to the real binary, default `claude-real.exe` next to the launcher
- `CLAUDE_TRAP_REWRITE` / `rewrite` - `0` turns off the POPCNT patching (slower but simpler)
- `CLAUDE_TRAP_VERBOSE` / `verbose` - `1` logs every new emulated address
- `SIMDUTF_FORCE_IMPLEMENTATION` / `simdutf` - default `westmere`

Log is in `%TEMP%\claude-trap.log`. If you see `UNHANDLED #UD` there, some instruction isn't emulated yet,
open an issue with that line.

## Known issues

- Not official. A Claude Code or Bun update can break it.
- Only the instructions listed above are emulated. Anything else crashes Claude Code (nothing gets damaged).
- The PCMPxSTRx emulation is the most complicated part. Works for me, but a bug there would show up as weird text handling.
- Runs Claude Code under a debugger, so you can't attach another one. Killing the launcher kills Claude Code too.
- Antivirus might not like a program that writes to another process's memory, or the Image File Execution Options entries
  (malware uses them too).
- Startup is still a few seconds slower than on a modern CPU.
- A new version works once the task has checked its signature, up to about 20 seconds after the download on my machine.
  The app usually downloads it well before using it. If you still get the SSE4.2 error, open a new session.

Related: anthropics/claude-code#85571, anthropics/claude-code#105074

## Po polsku

Uruchamia najnowszy Claude Code (terminal i zakladka Code -> Local w aplikacji Claude) na procesorach bez SSE4.2,
np. Core 2 / Penryn. Wymaga Windows 10/11 x64 i Git for Windows. W aplikacji trzeba raz otworzyc zakladke Code
(nawet z bledem), zeby pobrala Claude Code.

    powershell -ExecutionPolicy Bypass -File install.ps1
    powershell -ExecutionPolicy Bypass -File test.ps1

Instalator raz poprosi o uprawnienia administratora. Buduje launcher w `C:\Program Files\claude-trap`, dodaje wpisy
w rejestrze (HKLM, Image File Execution Options) i zadanie `claude-trap`, ktore samo obsluguje nowe wersje Claude Code.
Plikow aplikacji nie zmienia. Antywirus moze zglosic te wpisy.

Od Claude Code 2.1.336 stara wersja launchera nie dziala, a aplikacja przywraca podmieniony `claude.exe`. Jesli uzywales
starych skryptow, pobierz repo ponownie i uruchom `install.ps1`. W samym terminalu wystarczy ponowne `build.cmd`.

Wycofanie: `install.ps1 -Uninstall`. Nieoficjalne, na wlasne ryzyko.

## License

MIT
