# Umbrel sources this file and derives independent stable credentials from its device seed.
export SFS_POSTGRES_PASSWORD="$(derive_entropy "app-${APP_ID}-postgres")"
export SFS_SESSION_SECRET="$(derive_entropy "app-${APP_ID}-session")"
export SFS_CRON_SECRET="$(derive_entropy "app-${APP_ID}-cron")"
export SFS_METRICS_TOKEN="$(derive_entropy "app-${APP_ID}-metrics")"
