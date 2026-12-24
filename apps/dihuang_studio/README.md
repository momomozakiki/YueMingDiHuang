# dihuang_studio

YueMingDiHuang Studio, the node canvas as a Windows app.

```
flutter run -d windows
```

The studio has one window for each signed-in user, so close an installed one before `flutter run`:
otherwise that one comes to the front and the new one ends.

## Installer

`installer/studio.iss` is an [Inno Setup 6](https://jrsoftware.org/isinfo.php) script. The
Release workflow (`.github/workflows/release.yml`), started by hand, runs it after a release build; on your own
Windows PC with Inno Setup installed:

```
flutter build windows --release
iscc /DAppVersion=0.8.0 installer\studio.iss
```

The installer lands in `build\installer`. It installs for the current user, under
`%LOCALAPPDATA%\Programs\YueMingDiHuang Studio`, with no administrator. It is not signed.

See [docs/plans/state.md](../../docs/plans/state.md) for what each stage added.
