# SmartFlowSocial Community App Store

The Umbrel 2.x wrapper in `candidate/` is unqualified. The store will show SmartFlowSocial after a
qualified app is promoted to the repository root. The service layout passed a Docker smoke check including migrations,
web and worker health, and private database and metrics access. Umbrel proxy, signer, upgrade,
and backup behavior require testing on umbrelOS. Until then, use the
[SmartFlowSocial installation guide](https://github.com/smartflowsocial/smartflowsocial/blob/main/docs/getting-started/installation.md).

## Release a qualified update

Use the tag and public OCI index digest from the corresponding immutable SmartFlowSocial
release's **Publish stable OCI index** Actions summary. Replace the candidate's `SFS_IMAGE`
interpolation with that full image reference. Set the manifest version to the same application
version and summarize the update in `releaseNotes`. Keep the app ID, database major versions,
secret labels, and data paths stable across upgrades. Move the package to the root once it passes
the platform qualification procedure. Umbrel uses the store's default branch for updates.

On Umbrel 2.x, open **App Store → Community App Stores** and add
`https://github.com/smartflowsocial/smartflowsocial-umbrel`. Install SmartFlowSocial, open it over
trusted HTTPS, and sign in with a NIP-07 or NIP-46 signer. Umbrel's login gates opening the app.
Nostr sign-in remains separate and keys stay in the signer.

PostgreSQL and Redis data are in the app's persistent data directory and included in Umbrel
backups. The wrapper derives distinct PostgreSQL, session, cron, and metrics credentials from
Umbrel's device seed. Preserve the seed during full-server restoration. Stop SmartFlowSocial
before a backup, upgrade, or recovery rehearsal, and isolate relay and wallet traffic for any restore.

The default install uses public Nostr read providers. App settings can override NostrMash and Primal
URLs. Choose a compatible Blossom provider in **Settings → Media** or connect an optional NWC wallet
in **Settings → Payments**. For advanced configuration, a server administrator can set private
provider tokens, object storage, or a Blastr endpoint in `config/integrations.env` under the
app's current data root. Use the same `NAME=value` names as the
[configuration reference](https://github.com/smartflowsocial/smartflowsocial/blob/main/docs/reference/configuration.md),
restrict file access to the administrator, and restart the app. No companion service is installed
by this store.

For an official-store submission, keep the same app service definitions, use the official
unprefixed ID in the directory, manifest, and proxy host, and follow Umbrel's artwork and submission
guidance. The app ID change creates a different install on Umbrel. Keep a backup and follow a tested
migration if switching stores.

[Umbrel packaging guide](https://github.com/getumbrel/umbrel-apps) ·
[Platform qualification procedure](https://github.com/smartflowsocial/smartflowsocial/blob/distribution/self-host-platforms/docs/getting-started/native-packages.md)
