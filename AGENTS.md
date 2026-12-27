# Codex: iPhone IPA build fallback

The owner prefers **free builds only**. Keep GitHub Actions as the primary build, and use Codemagic on the same existing GitHub account as the backup if the primary runner is unavailable or its quota is exhausted. Do not change bundle IDs, signing identities, account connections, repository visibility, or publish releases without explicit authorization. Never activate paid usage or use paid machines. Confirm sufficient remaining free personal-account Mac mini M2 minutes before requesting a build; stop if unknown or insufficient. Do not launch unnecessary duplicate builds.

- Codemagic app: https://codemagic.io/app/6b2abd7213ea83b42bea31ca/settings
- Workflow: `roleai-unsigned`; branch: `main`.
- Build configuration: `codemagic.yaml` in the checked-out revision.
- On-demand: if Codemagic webhook is active, create/push a unique `codemagic-ipa-<short-commit>` tag on the exact approved commit. The tag does not publish a release.
- Use Codemagic's official REST API only if `CM_API_TOKEN` is already present as a securely configured runtime secret (never commit, print or request it in chat), or use the authenticated dashboard. If relying on tag triggers, check the webhook is enabled and the existing YAML matches the tag; never push a tag just to test when a real build is not needed.
- Inspect build status, artifact names and SHA256SUMS. Verify ZIP integrity, expected bundle identifier/version and arm64 executable. An unsigned IPA needs personal signing; CI is not an on-device test. Report exact failures without claims of success.
- Do not publish to an app store, upload to public releases, or add paid features.
- Future repositories: add the iOS repo to the same personal Codemagic account, create a project-specific `codemagic.yaml` with `mac_mini_m2`, appropriate Xcode version and a hard duration cap, use on-demand tag-only triggers (`codemagic-ipa-*`) with a working webhook, and keep this instruction in its root `AGENTS.md`. Never apply mismatched build commands blindly.
