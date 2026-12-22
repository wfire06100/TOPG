# TOPG changelog

This file contains reviewed TOPG release highlights. The upstream COPG-VD history remains in CHANGELOG.md.

Before publishing, add user-facing changes under Unreleased (Added, Fixed, Changed, Removed, Security as appropriate). Before preparing the following release, archive the published highlights under their exact version heading and start a fresh Unreleased section. The generator also accepts an exact version heading for a planned release. An unchanged Unreleased section is not repeated when it matches the previous published source revision.

The release generator adds a separate technical audit of TOPG and engine commits since the previous stable published release. Commit messages are not automatically promoted to reviewed feature claims. Initial publication establishes a baseline instead of dumping all repository history. API, provenance and comparison failures stop publication rather than silently dropping changes.

The existing workflow appends corresponding-source notices and then copies the final release description to changelog.md. Do not edit only the GitHub release description after publication: synchronize the description and changelog.md asset together. This change does not repair already published assets.

## [Unreleased]

### Added
- TEE: RKP manufacturer spoofing matched to the active keybox (map[3]), with a per-app whitelist; applied through props and Zygisk and refreshed when the keybox changes.
- TEE: Reset boot hash diagnostic action with a bilingual confirmation dialog, for devices whose stored hash differs from `ro.boot.vbmeta.digest`.
- TEE: fingerprint renewal scheduling in minutes, with bilingual help; manual fingerprint actions stay in Tools.
- TEE: the engine resolves the live VBMeta digest at each attestation and falls back to a root `getprop` read when the property is unavailable; keybox provenance is tracked and stale attestation keys are retired.
- WebUI: Block mode for Device fields; blocked values are preserved through automatic updates.
- WebUI: TEE security-patch synchronization after a config save and after a successful profile fetch, with diagnostics in `update.log`.
- Fingerprint: signed profile feed (ed25519, fail-closed), channel detection (release/beta/canary) from the fingerprint, and a direct build.prop index for non-Tegu devices.
- Performance: reduced attestation generation time and duck-detector integration.

### Fixed
- Fingerprint renewal restarts Play services after props and RKP are applied, and logs the result.
- The shared TEE logger no longer creates a lock file; 32 KB rotation and `600` permissions are kept.
- JSON formatting no longer leaves escaped slashes in fingerprint values.
- The slow-run diagnostic reports a valid duration.

### Changed
- TEE logs are centralized in `update.log`; retired per-feature logs are removed at install.
- Fingerprint scheduler operations are serialized so a tick cannot overlap a manual check or apply.

## v6.12.0-b21.1

### Added
- TOPG manager update channel with release-hosted update.json and changelog.md.
- Release-time checks for matching module/update metadata and increasing versionCode.
