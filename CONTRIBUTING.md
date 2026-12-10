# Contributing to MisBlocks

Thanks for helping improve MisBlocks! This guide covers the basics of setting
up the project and submitting changes.

## Before you start

- Use **Godot 4.7** (standard build).
- Search existing issues before opening a new one.
- For large features or format changes, open an issue first so the approach can
  be discussed.
- By contributing, you agree that your changes are licensed under the project's
  [MIT License](LICENSE).

## Development setup

1. Fork and clone the repository.
2. Open the project in Godot (`project.godot`).
3. Run the editor with `godot --path .` or the client with
   `godot --path . -- --client`.
4. Make sure the project imports without errors:

   ```bash
   godot --headless --editor --path . --quit
   ```

## Code style

- GDScript files use tabs for indentation and `snake_case` names.
- Classes and `class_name` declarations use `PascalCase`.
- Prefer typed variables and return types (`-> void`, `-> int`, …).
- Keep functions focused; split very large files when practical.
- Keep user-facing text in English.
- Do not add debug prints for temporary experiments. Use the existing logging
  style when a message is genuinely useful.
- Follow the structure and naming of the surrounding code.

## Pull requests

- Keep each pull request focused on one change.
- Describe what changed, why, and how you tested it.
- Include screenshots or a short recording for UI changes.
- Update the relevant documentation in `docs/` or `docs/en/` when behaviour
  changes.
- Do not commit generated files (`build/`, `play/`, `.godot/`,
  `installer/payload/`, `installer/out/`, Android build caches) or personal
  `.mbproj` worlds.

## Reporting bugs

Use the issue tracker and include:

- Operating system and Godot version.
- Steps to reproduce.
- Expected and actual behaviour.
- Relevant log lines from the editor/client output (remove tokens and personal
  data first).
- A minimal `.mbproj` or MisLua script when the bug depends on content.

## Security

Do not report security issues in public issues. See [SECURITY.md](SECURITY.md).
