# SmartFlowSocial Community App Store

The Umbrel 2.x package is under qualification in `candidate/`. The store will show
SmartFlowSocial after a package pinned to the public release has been verified and promoted
to the repository root. Until then, use the
[SmartFlowSocial installation guide](https://github.com/smartflowsocial/smartflowsocial/blob/main/docs/getting-started/installation.md).

A disposable umbrelOS 2.1.1 container on a native ARM64 Linux VM passed installation,
database migration, trusted HTTPS and Umbrel authentication, browser sign-in with NIP-07
and NIP-46 signer fixtures, and a package update and service restart. A full backup to
an isolated network share was restored on a separate ARM64 instance. PostgreSQL and
Redis data, installation secrets, and SmartFlowSocial session continuity were verified.
The idle app services used about 510 MiB of container memory, excluding umbrelOS and its
Docker VM. The qualification used a local candidate image. AMD64 Umbrel hardware and
installation from the public pinned release remain to be tested.

## Qualify a candidate

Copy the candidate app directory to the root of a disposable test store and retain
`umbrel-app-store.yml` at that root. Set the exact public image pin and manifest version as
described below. Add the test store URL in **App Store → Community App Stores** on a disposable
Umbrel 2.x installation. Use a disposable signer and relay, and follow the platform qualification
procedure linked below.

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
