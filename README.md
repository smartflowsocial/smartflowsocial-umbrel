# SmartFlowSocial Community App Store

Run the open-source SmartFlowSocial publishing toolkit on Umbrel for Nostr scheduling,
analytics, and Lightning-powered giveaways and contests. The application is public domain
under the [Unlicense](https://github.com/smartflowsocial/smartflowsocial/blob/main/LICENSE).

## Install on Umbrel 2.x

Open **App Store → Community App Stores** and add
`https://github.com/smartflowsocial/smartflowsocial-umbrel`. Install SmartFlowSocial, open it over
trusted HTTPS, and sign in with a NIP-07 or NIP-46 signer. Umbrel's login gates opening the app.
Nostr sign-in remains separate and keys stay in the signer.

The package uses an official application image pinned to its public OCI index. Both AMD64 and
ARM64 passed runtime qualification on disposable umbrelOS 2.1.1 containers with native CPU
execution. AMD64 ran on a GitHub-hosted Linux runner. ARM64 ran in a Docker Desktop Linux VM.
Physical Umbrel devices were outside the qualification.

The rehearsals covered public-store installation, migrations, web and worker health, trusted HTTPS,
Umbrel authentication, browser sign-in with NIP-07 and NIP-46 signer fixtures, and signed delivery
to an isolated relay. Restart and a metadata-only package update preserved application state.
A full backup restored PostgreSQL, Redis, the device seed, and session continuity on a separate
instance. The AMD64 rehearsal also checked draft, queue, template, Analytics, and private ports.

| Environment | Idle app memory | App memory around scheduled delivery |
| --- | ---: | ---: |
| AMD64 | 647 MiB | 578 MiB |
| ARM64 | about 510 MiB | — |

These one-time Docker samples cover the web, worker, PostgreSQL, and Redis. The AMD64 samples
totalled 0.88% CPU while idle and 23.26% around delivery. They exclude umbrelOS and its VM.
See the [AMD64 qualification run](https://github.com/smartflowsocial/smartflowsocial-umbrel/actions/runs/52152200112).

PostgreSQL and Redis data are in the app's persistent data directory and included in Umbrel
backups. The wrapper derives distinct PostgreSQL, session, cron, metrics, wallet encryption, and
broadcast unsubscribe secrets from Umbrel's device seed. Preserve the same seed during full-server
restoration. Stop SmartFlowSocial before a backup, upgrade, or recovery rehearsal, and isolate relay
and wallet traffic during a restore. Existing wallet connections remain readable after upgrading to
v1.0.9. New connections use the dedicated wallet key. The
[wallet recovery guide](https://github.com/smartflowsocial/smartflowsocial/blob/main/docs/operations/wallet-key-cutover.md)
covers migrating saved connections and restoring backups made before the upgrade.

The default install uses public Nostr read providers. App settings can override NostrMash and Primal
URLs. Choose a compatible Blossom provider in **Settings → Media** or connect an optional NWC wallet
in **Settings → Payments**. For advanced configuration, a server administrator can set private
provider tokens, object storage, or a Blastr endpoint in `config/integrations.env` under the
app's current data root. Use the same `NAME=value` names as the
[configuration reference](https://github.com/smartflowsocial/smartflowsocial/blob/main/docs/reference/configuration.md),
restrict file access to the administrator, and restart the app. No companion service is installed
by this store.

## Update the package

Use the tag and public OCI index digest from the corresponding immutable SmartFlowSocial
release's **Publish stable OCI index** Actions summary. Update the image pin and manifest version,
then summarize the update in `releaseNotes`. Keep the app ID, database major versions, secret
labels, and data paths stable across upgrades. Rehearse the update and restore in a disposable
Umbrel store before pushing the package to this repository's default branch.

The Community App Store is the current installation path. The
[official-store packaging PR](https://github.com/getumbrel/umbrel-apps/pull/6958) uses the separate
`smartflowsocial` app ID. The community app keeps its existing `smartflowsocial-scheduler` ID.
Switching stores creates a separate app installation and data directory. Keep a backup and use a
tested migration if you decide to move existing data.

The [original app request](https://github.com/getumbrel/umbrel-apps/issues/6957) links the project and
the community qualification evidence.

[Umbrel packaging guide](https://github.com/getumbrel/umbrel-apps) ·
[Platform qualification procedure](https://github.com/smartflowsocial/smartflowsocial/blob/main/docs/getting-started/native-packages.md)
