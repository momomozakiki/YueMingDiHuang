A test build of YueMingDiHuang Studio for Windows 10 and 11 (64-bit).

## Install

1. Download `YueMingDiHuang-Studio-<version>-setup.exe` below.
2. Open it. The installer is not signed, so Windows SmartScreen may say
   "Windows protected your PC". Choose **More info**, then **Run anyway**.
3. It installs for your Windows user only and needs no administrator:
   `%LOCALAPPDATA%\Programs\YueMingDiHuang Studio`. It adds a Start menu
   shortcut, and a desktop shortcut if you tick it.

Running a newer installer updates the copy you have. Uninstall it from
Windows Settings > Apps. Your graphs, settings and connections stay in
`%LOCALAPPDATA%\YueMingDiHuang` after an uninstall.

## Keys

The studio never stores API keys. For DeepSeek, set a Windows user
environment variable named `DEEPSEEK_API_KEY`, then reopen the studio. A
local Ollama or SGLang engine needs no key.

## What was checked

The release workflow built this installer on a Windows runner, installed it
silently, opened the studio for 20 seconds, closed it and uninstalled it.
Nobody has clicked through it on a real PC yet.
