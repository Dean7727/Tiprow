# Contributing to Tiprow Personal

Thank you for your interest! Contributions are welcome — here are the basics.

## Platform scope

This project targets **Windows only**. The `macos/` and `linux/` directories exist in the repo but are unsupported. PRs that break Windows in order to support other platforms will not be merged.

## Development setup

```bash
git clone https://github.com/your-org/tiprow-personal.git
cd tiprow-personal
flutter pub get
flutter run -d windows
```

## Before submitting a PR

- `flutter analyze` must pass with no errors
- Stick to the `AppTheme` token system — no hardcoded colors or `Colors.*`
- Keep UI and service logic separate (screens call services, services never import screens)
- Keep comments minimal — only write one when the *why* is non-obvious

## Adding a new connection type

1. Add dialect detection in `SqlConnectionService` (`isMysql`/`isPostgres` pattern)
2. Implement `listDatabases()`, `listTablesForDatabase()`, `primaryKeys()` for the new dialect
3. Add the type constant to `db_service.dart`
4. Wire up the add-connection dialog in `home_screen.dart`

## Adding a new design token

1. Add the field to `AppTheme` in `lib/widgets/ui/primitives_v2.dart`
2. Set values in both `AppTheme.dark()` and `AppTheme.light()` constructors
3. Use `t.<tokenName>` in widgets — never inline hex

## Reporting bugs

Open a GitHub issue with:
- Steps to reproduce
- Expected vs actual behavior
- Flutter version (`flutter --version`)
- Windows version
