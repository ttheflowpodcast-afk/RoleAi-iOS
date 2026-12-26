# Contributing to Resona

For a first contribution, try translating a remaining diagnostic, adding a regression test for an audio boundary, or improving the model build guide. Search existing issues before starting a larger change.

1. Fork the repository and create a branch from resona.
2. Keep audio callbacks free of file access, locks and inference. Preserve cancellation, thermal checks and model integrity checks.
3. Add Swift files to the synchronized Resona folder in Xcode. Keep user-facing strings in English and Arabic.
4. Run the [developer checks](README.md#developer-checks). Build the device target after changing the project.
5. Describe the behavior change, tests performed and remaining device checks in a pull request. For speed claims include device, OS, route, model precision and whether the run was cold or warm.

Use generated test signals. Do not submit personal voice recordings, embeddings, trained profiles, model binaries, authentication data or private logs. Contributions to the original code use GPL-3.0-only.

## Community expectations

Discuss results and reproducible examples respectfully. Do not harass contributors, expose private information or post impersonation samples. Maintainers may remove abusive material and restrict participation. Use GitHub's reporting tools for harassment or privacy incidents.

## Reviewing a model change

The source checkout is intentionally small. Model branches contain data and licensing notices. Do not merge them into main. Each branch in `Scripts/packs.lock` is pinned to an independent commit. The mobile catalogs check the logical contents of each ZIP, even when GitHub changes archive metadata.

For example, save the GTCRN ZIP from the [guide](MODELS.md) as `gtcrn.zip` and run the following command from the repository root.

```bash
python3 Scripts/verify_pack.py roleai-gtcrn-1 gtcrn.zip
```

For lab downloads use `Speaker` or `MeanStep` in place of the branch name. A passing digest check establishes file integrity only. For a new conversion include the upstream revision, model terms, exact graph shapes, synthetic test vectors and numerical errors. Verify the microphone and audio route on a physical device before making latency claims.

## Preparing an iPhone release

Run **Xcode device build** from resona. Select a standard macOS runner and opt into publication for release builds only. The release job verifies the IPA digest and uploads it as an unsigned prerelease. Never commit Apple credentials or provisioning profiles.

## Preparing a model release

A maintainer creates a draft release targeting the release branch, then runs **Verify and stage release archives** from resona with its tag. The workflow checks the exact model commits, verifies every pack and uploads files and SHA256SUMS to the draft. Review the resulting list before publishing. The workflow cannot publish a release on its own.
