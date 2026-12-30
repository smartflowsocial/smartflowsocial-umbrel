#!/usr/bin/env bash
set -euo pipefail

app=smartflowsocial
store=https://github.com/xdzczk/umbrel-apps
os=ghcr.io/getumbrel/umbrelos:2.1.1@sha256:c517d38ca41b1b6e54248091f4817008039ae3ecd736eafc4198e2dca1808b91
root="$PWD/qualification"
source "$root/official-submission.env"
[[ "$SFS_APP_SHA" =~ ^[0-9a-f]{40}$ ]]
expected_commit="$SFS_APP_SHA"
export UMBREL_TEST_DIR="$root"
export CHROME_BIN="$(command -v google-chrome || command -v chromium)"
test "$(uname -m)" = x86_64
echo "Runner $(uname -m), Docker $(docker info --format '{{.Architecture}}'), nested KVM $(test -c /dev/kvm && echo available || echo unavailable)"
df -h .
npm install --prefix "$root" --no-audit --no-fund playwright-core nostr-tools@2.26.1

umask 077
owner_password=$(openssl rand -hex 32)
backup_password=$(openssl rand -hex 32)
export SMB_FIXTURE_PASSWORD="$(openssl rand -hex 32)"
for secret in "$owner_password" "$backup_password" "$SMB_FIXTURE_PASSWORD"; do
  printf '::add-mask::%s\n' "$secret"
done

retry() {
  local attempt
  for attempt in $(seq 1 36); do
    if "$@"; then return 0; fi
    sleep 5
  done
  return 1
}
device() { docker exec "$guest" "$@"; }
client() { device umbreld client "$@"; }
inside() { device docker "$@"; }
healthy() {
  test "$(inside inspect "${app}_web_1" --format '{{.State.Health.Status}}')" = healthy &&
    test "$(inside inspect "${app}_worker_1" --format '{{.State.Health.Status}}')" = healthy
}
boot() {
  docker run -d --name "$guest" --privileged --cgroupns=host \
    --network qual-fixtures --volume "$guest:/data" -p "127.0.0.1:$1:3083" "$os" /sbin/init
  retry client user.exists.query
  test "$(inside info --format '{{.Architecture}}')" = x86_64
}
health() {
  inside exec "${app}_web_1" wget -q -O - --header='Accept: application/json' http://127.0.0.1:3000/healthcheck
}
login() {
  device cat /home/umbrel/umbrel/lan-ingress/ca.pem > "$root/umbreld-ca.pem"
  jq -nc --arg password "$owner_password" '{password:$password}' |
    docker exec -i "$guest" curl -fsS --noproxy '*' \
      --cacert /home/umbrel/umbrel/lan-ingress/ca.pem \
      -H 'Content-Type: application/json' --data-binary @- \
      -c /tmp/sfs-fixture.cookies -o /dev/null https://127.0.0.1/trpc/user.login
  device awk '$6=="__Host-UMBREL_APP_SESSION_HTTPS" {print $6"="$7}' /tmp/sfs-fixture.cookies > "$root/umbreld-cookie"
  test -s "$root/umbreld-cookie"
}
analytics() {
  { cat "$root/umbreld-cookie"; cat "$root/smartflowsocial-cookie"; printf '\n'; } |
    paste -sd ';' - | sed 's/^/Cookie: /' > "$root/headers"
  curl -fsS --cacert "$root/umbreld-ca.pem" -H @"$root/headers" "https://127.0.0.1:$1/dashboard/analytics" > "$root/analytics"
  grep -q Analytics "$root/analytics"
}
db() { inside exec "${app}_sfs-postgres_1" psql -U smartflow -d smartflow -tAc "$1"; }
redis() { inside exec "${app}_sfs-redis_1" redis-cli "$@"; }
state_fingerprint() {
  device sha256sum /home/umbrel/umbrel/db/umbrel-seed/seed | cut -d' ' -f1
  inside exec "${app}_worker_1" node -e '
    const crypto = require("node:crypto");
    const purposeKeys = [process.env.WALLET_ENCRYPTION_KEY, process.env.BROADCAST_UNSUBSCRIBE_SECRET];
    if (purposeKeys.some(value => !/^[a-f0-9]{64}$/.test(value)) ||
        new Set([...purposeKeys, process.env.SESSION_SECRET]).size !== 3) process.exit(1);
    for (const key of ["SESSION_SECRET", "CRON_SECRET", "METRICS_TOKEN", "DATABASE_URL", "WALLET_ENCRYPTION_KEY", "BROADCAST_UNSUBSCRIBE_SECRET"]) {
      const value = process.env[key];
      if (!value || value.length < 32) process.exit(1);
      console.log(crypto.createHash("sha256").update(value).digest("hex"));
    }'
}
assert_fixture() {
  test "$(db 'SELECT count(*) FROM "QueueType" WHERE name = '\''Isolated qualification queue'\''')" = 1
  test "$(db 'SELECT count(*) FROM "Template" WHERE name = '\''Isolated qualification template'\''')" = 1
  test "$(db 'SELECT count(*) FROM "Post" WHERE content = '\''Isolated qualification draft'\'' AND "currentState" = '\''DRAFT'\''')" = 1
  test "$(redis GET sfs-qualification)" = persists
  test "$(state_fingerprint)" = "$secrets"
}
measure() {
  local ids
  ids=$(inside ps --filter "label=com.docker.compose.project=$app" -q)
  inside stats --no-stream --format '{{.Name}} {{.MemUsage}} {{.CPUPerc}}' $ids
}

docker network create --subnet 10.250.73.0/24 qual-fixtures
guest=umbrel-qual
boot 23080
client user.register.mutate --name Qualification --password "$owner_password"
(umask 022
git clone --depth 1 --filter=blob:none --sparse --branch add-smartflowsocial "$store" "/tmp/official-package"
git -C /tmp/official-package sparse-checkout set smartflowsocial
test "$(git -C /tmp/official-package rev-parse HEAD)" = "$SFS_OFFICIAL_SHA"
)
official_store=/home/umbrel/umbrel/app-stores/getumbrel-umbrel-apps-github-53f74447
retry device test -d "$official_store"
tar -C /tmp/official-package -cf - smartflowsocial | docker exec -i "$guest" tar --no-same-owner -xf - -C "$official_store"
grep -q '^id: smartflowsocial$' /tmp/official-package/smartflowsocial/umbrel-app.yml
if ! client apps.install.mutate --appId "$app"; then
  inside logs --tail 60 "${app}_sfs-postgres_1" || true
  inside logs --tail 30 "${app}_migrate_1" || true
  df -h .
  exit 1
fi
retry healthy
health | jq -e --arg sha "$expected_commit" 'select(.status=="ok" and .deploymentMode=="self-hosted" and .sourceCommit==$sha)'
test "$(inside inspect "${app}_migrate_1" --format '{{.State.ExitCode}}')" = 0
test "$(inside exec "${app}_web_1" id -u)" -ne 0
test "$(inside exec "${app}_worker_1" id -u)" -ne 0
for service in web worker sfs-postgres sfs-redis; do
  name="${app}_${service}_1"
  iid=$(inside inspect "$name" --format '{{.Image}}')
  test "$(inside image inspect "$iid" --format '{{.Architecture}}')" = amd64
  test -z "$(inside port "$name")"
done
test "$(inside network inspect "${app}_backend" --format '{{.Internal}}')" = true
for service in sfs-postgres sfs-redis; do
  test "$(inside inspect "${app}_${service}_1" --format '{{len .NetworkSettings.Networks}}')" = 1
done
device ss -ltn | awk '{print $4}' | grep -Eq ':(5432|6379|3010|3011)$' && exit 1
echo 'Fresh store install, native AMD64 service images, migration, health, and port isolation passed'
secrets=$(state_fingerprint)
login
export NODE_EXTRA_CA_CERTS="$root/umbreld-ca.pem"
export UMBREL_TEST_SPKI=$(openssl s_client -connect 127.0.0.1:23080 -showcerts </dev/null 2>/dev/null |
  openssl x509 -pubkey -noout | openssl pkey -pubin -outform DER | openssl dgst -sha256 -binary | openssl base64 -A)
SFS_SIGNIN_GENERATION=patched node "$root/test-proxy.mjs"
node "$root/test-browser.mjs"
node "$root/test-remote-browser.mjs"
analytics 23080
client apps.restart.mutate --appId "$app"
retry healthy
analytics 23080
test "$(state_fingerprint)" = "$secrets"
echo 'Official package restart preserved the signed browser session and dedicated wallet and unsubscribe keys.'
