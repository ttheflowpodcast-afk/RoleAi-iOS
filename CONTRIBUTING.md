# Contributing to RoleAi

For a first contribution, try translating a remaining diagnostic, adding a regression test for an audio boundary, or improving the model build guide. Search existing issues before starting a larger change.

1. Fork the repository and create a branch from main.
2. Keep audio callbacks free of file access, locks and inference. Preserve cancellation, thermal checks and model integrity checks.
3. Add new app files to the fileOrder array in RoleAi/project.json. Keep user-facing strings in English and Arabic.
4. Run the [developer checks](README.md#developer-checks). Regenerate the app ZIP after changing the project.
5. Describe the behavior change, tests performed and remaining device checks in a pull request. For speed claims include device, OS, route, model precision and whether the run was cold or warm.

Use generated test signals. Do not submit personal voice recordings, embeddings, trained profiles, model binaries, authentication data or private logs. Contributions to the original code use GPL-3.0-only.

## Community expectations

Discuss results and reproducible examples respectfully. Do not harass contributors, expose private information or post impersonation samples. Maintainers may remove abusive material and restrict participation. Use GitHub's reporting tools for harassment or privacy incidents.
