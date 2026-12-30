#!/usr/bin/env bash
set -euo pipefail

app=smartflowsocial-scheduler
store=https://github.com/smartflowsocial/smartflowsocial-umbrel
os=ghcr.io/getumbrel/umbrelos:2.1.1@sha256:c517d38ca41b1b6e54248091f4817008039ae3ecd736eafc4198e2dca1808b91
root="$PWD/qualification"
source "$root/security-candidate.env"
expected_commit=${SFS_BASE_SHA:-6eb5d80ec54dba1a2d8e576806ac49ac46620fd5}
base_signin=${SFS_BASE_SIGNIN:-legacy}
test "$base_signin" = legacy || test "$base_signin" = patched
test "$SFS_UPGRADE_SHA" = "$(printf '%s' "$SFS_UPGRADE_SHA" | grep -Ex '[0-9a-f]{40}')"
test "$SFS_WRAPPER_SHA" = "$(printf '%s' "$SFS_WRAPPER_SHA" | grep -Ex '[0-9a-f]{40}')"
case "$(uname -m)" in
  x86_64) image_arch=amd64 ;;
  aarch64) image_arch=arm64 ;;
  *) exit 1 ;;
esac
export UMBREL_TEST_DIR="$root"
CHROME_BIN="$(command -v google-chrome || command -v chromium || true)"
echo "Runner $(uname -m), Docker $(docker info --format '{{.Architecture}}'), nested KVM $(test -c /dev/kvm && echo available || echo unavailable)"
df -h .
npm install --prefix "$root" --no-audit --no-fund playwright-core nostr-tools@2.26.1
if [[ -n "$CHROME_BIN" ]]; then
  export CHROME_BIN
else
  unset CHROME_BIN
  "$root/node_modules/.bin/playwright-core" install --with-deps chromium
fi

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
    --network qual-fixtures --volume "$guest:/data" -p "127.0.0.1:$1:3080" "$os" /sbin/init
  retry client user.exists.query
  test "$(inside info --format '{{.Architecture}}')" = "$(uname -m)"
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
    for (const key of ["SESSION_SECRET", "CRON_SECRET", "METRICS_TOKEN", "DATABASE_URL"]) {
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
client appStore.addRepository.mutate --url "$store"
client apps.install.mutate --appId "$app"
retry healthy
health | jq -e --arg sha "$expected_commit" 'select(.status=="ok" and .deploymentMode=="self-hosted" and .sourceCommit==$sha)'
test "$(inside inspect "${app}_migrate_1" --format '{{.State.ExitCode}}')" = 0
for service in web worker sfs-postgres sfs-redis; do
  name="${app}_${service}_1"
  iid=$(inside inspect "$name" --format '{{.Image}}')
  test "$(inside image inspect "$iid" --format '{{.Architecture}}')" = "$image_arch"
  test -z "$(inside port "$name")"
done
test "$(inside network inspect "${app}_backend" --format '{{.Internal}}')" = true
for service in sfs-postgres sfs-redis; do
  test "$(inside inspect "${app}_${service}_1" --format '{{len .NetworkSettings.Networks}}')" = 1
done
device ss -ltn | awk '{print $4}' | grep -Eq ':(5432|6379|3010|3011)$' && exit 1
echo 'Fresh store install, native architecture service images, migration, health, and port isolation passed'
secrets=$(state_fingerprint)
login
export NODE_EXTRA_CA_CERTS="$root/umbreld-ca.pem"
export UMBREL_TEST_SPKI=$(openssl s_client -connect 127.0.0.1:23080 -showcerts </dev/null 2>/dev/null |
  openssl x509 -pubkey -noout | openssl pkey -pubin -outform DER | openssl dgst -sha256 -binary | openssl base64 -A)
SFS_SIGNIN_GENERATION="$base_signin" node "$root/test-proxy.mjs"
node "$root/test-browser.mjs"
node "$root/test-remote-browser.mjs"
analytics 23080
echo 'Idle service sample:'
measure

device sh -ec '
  folder=/home/umbrel/umbrel/app-data/smartflowsocial-scheduler/data/config
  umask 077
  mkdir -p "$folder"
  printf "%s\n" NOSTR_PUBLISHER_ALLOW_PRIVATE_RELAYS=true > "$folder/integrations.env"
'
client apps.restart.mutate --appId "$app"
retry healthy
inside network disconnect umbrel_main_network "${app}_worker_1"
image=$(inside inspect "${app}_worker_1" --format '{{.Config.Image}}')
inside run -d --name relay-fixture --network "${app}_backend" --entrypoint node "$image" --input-type=module -e '
import { WebSocketServer } from "ws";
import { verifyEvent } from "nostr-tools";
const server = new WebSocketServer({port: 18280});
server.on("connection", (socket) => socket.on("message", (raw) => {
  const [type, event] = JSON.parse(String(raw));
  if (type !== "EVENT") return;
  const valid = verifyEvent(event);
  if (valid) console.log("EVENT", event.id);
  socket.send(JSON.stringify(["OK",event.id,valid,""]));
}));
'
relay_addr=$(inside inspect relay-fixture --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}')
event_id=$(docker exec -i "$guest" docker exec -i -e "RELAY_ADDR=$relay_addr" "${app}_worker_1" node --input-type=module <<'JS'
import { createCipheriv, pbkdf2Sync, randomBytes } from 'node:crypto'
import { finalizeEvent, generateSecretKey } from 'nostr-tools'
import { PrismaClient } from '@prisma/client'
import { PrismaPg } from '@prisma/adapter-pg'
import { Queue } from 'bullmq'
import Redis from 'ioredis'
const prisma = new PrismaClient({adapter:new PrismaPg({connectionString:process.env.DATABASE_URL})})
const connection = new Redis(process.env.REDIS_URL,{maxRetriesPerRequest:null})
const queue = new Queue('scheduled-posts',{connection})
try {
  const event = finalizeEvent({
    kind:1,created_at:Math.floor(Date.now()/1000),tags:[],content:'Isolated Umbrel runtime qualification',
  },generateSecretKey())
  const user = await prisma.user.create({data:{
    npub:event.pubkey, isEnabled:true, publishRelaySource:'app', userRelays:['ws://'+process.env.RELAY_ADDR+':18280'],
  }})
  const salt = randomBytes(32)
  const iv = randomBytes(12)
  const key = pbkdf2Sync(process.env.SESSION_SECRET, salt, 100000, 32, 'sha512')
  const cipher = createCipheriv('aes-256-gcm', key, iv)
  const credential = 'nostr+walletconnect://' + 'a'.repeat(64) + '?relay=wss%3A%2F%2Fwallet.invalid&secret=' + 'b'.repeat(64)
  const encryptedNwc = Buffer.concat([Buffer.from([2]), salt, iv, cipher.update(credential), cipher.final(), cipher.getAuthTag()]).toString('base64')
  await prisma.user.update({where:{id:user.id},data:{encryptedNwc,nwcEnabled:false}})
  await prisma.queueType.create({data:{name:'Isolated qualification queue',scheduleConfig:{},userId:user.id}})
  const draft = await prisma.post.create({data:{
    userId:user.id,currentState:'DRAFT',postType:'TEXT',content:'Isolated qualification draft',
  }})
  await prisma.template.create({data:{name:'Isolated qualification template',postId:draft.id,userId:user.id}})
  const post = await prisma.post.create({data:{
    userId:user.id,currentState:'SCHEDULED',postType:'TEXT',postKind:'POST',content:event.content,
    signedEvent:event,signingState:'signed',dependencyMode:'standalone',scheduledAtUtc:new Date(Date.now()+1500),
  }})
  await queue.add('publish-post',{postId:post.id,userId:user.id,signedEvent:event},{jobId:post.id,delay:1500})
  console.log(event.id)
} finally {
  await prisma.$disconnect()
  await queue.close()
  connection.disconnect()
}
JS
)
test "$event_id" = "$(printf '%s' "$event_id" | grep -Ex '[0-9a-f]{64}')"
echo 'Active service sample around scheduled delivery:'
measure
event_seen() { inside logs relay-fixture 2>&1 | grep -qx "EVENT $event_id"; }
retry event_seen
test "$(inside logs relay-fixture | grep -c "^EVENT $event_id$")" = 1
redis SET sfs-qualification persists
assert_fixture
echo 'Signed scheduled event received exactly once by the isolated relay'

inside rm -f relay-fixture
device rm /home/umbrel/umbrel/app-data/smartflowsocial-scheduler/data/config/integrations.env
client apps.restart.mutate --appId "$app"
retry healthy
assert_fixture
analytics 23080
test "$(db "SELECT count(*) FROM \"Post\" WHERE \"nostrEventId\" = '$event_id'")" = 1
# Exercise the exact candidate package against the installed stable release.
candidate=$(mktemp -d)
(
  # These are public store files read by the platform install hook.
  umask 022
  git clone --depth 1 --sparse --branch "${SFS_WRAPPER_BRANCH:-security/application-v1.0.3}" "$store" "$candidate"
  git -C "$candidate" sparse-checkout set "$app"
)
test "$(git -C "$candidate" rev-parse HEAD)" = "$SFS_WRAPPER_SHA"
install_candidate() {
  local store_manifest
  store_manifest=$(device sh -ec '
    find /home/umbrel/umbrel/app-stores -name umbrel-app.yml -path "*/smartflowsocial-scheduler/umbrel-app.yml" | head -1
  ')
  test -n "$store_manifest"
  tar -C "$candidate" -cf - "$app" |
    docker exec -i "$guest" tar --no-same-owner -xf - -C "$(dirname "$(dirname "$store_manifest")")"
}
test "$(db 'SELECT count(*) FROM "User" WHERE "encryptedNwc" IS NOT NULL')" = 1
old_web=$(inside inspect "${app}_web_1" --format '{{.Id}}')
old_worker=$(inside inspect "${app}_worker_1" --format '{{.Id}}')
install_candidate
client apps.update.mutate --appId "$app"
retry healthy
health | jq -e --arg sha "$SFS_UPGRADE_SHA" 'select(.status=="ok" and .deploymentMode=="self-hosted" and .sourceCommit==$sha)'
test "$(inside inspect "${app}_migrate_1" --format '{{.State.ExitCode}}')" = 0
test "$(db "SELECT count(*) FROM information_schema.columns WHERE table_name = 'User' AND column_name = 'primarySignerProfile'")" = 0
test -z "$(inside ps -q --filter "id=$old_web")"
test -z "$(inside ps -q --filter "id=$old_worker")"
assert_fixture
wallet_keys_fingerprint() {
  inside exec "${app}_worker_1" node -e '
    const crypto = require("node:crypto");
    const keys = [process.env.WALLET_ENCRYPTION_KEY, process.env.BROADCAST_UNSUBSCRIBE_SECRET];
    if (keys.some(key => !/^[a-f0-9]{64}$/.test(key)) ||
        new Set([...keys, process.env.SESSION_SECRET]).size !== 3) process.exit(1);
    console.log(crypto.createHash("sha256").update(JSON.stringify(keys)).digest("hex"));'
}
wallet_command() {
  inside exec "${app}_worker_1" node build/migrate-wallet-encryption.js "$1" |
    awk '/^\{"current":[0-9]+,"pending":[0-9]+,"migrated":[0-9]+,"changed":[0-9]+,"unreadable":[0-9]+\}$/'
}
wallet_keys=$(wallet_keys_fingerprint)
wallet_command --apply | jq -e '.migrated == 1 and .changed == 0 and .unreadable == 0'
wallet_command --verify | jq -e '.current == 1 and .pending == 0 and .unreadable == 0'
test "$(db 'SELECT count(*) FROM "User" WHERE "encryptedNwc" IS NOT NULL AND "nwcEnabled"')" = 0
echo 'The wallet migration preserved the disabled state and authenticated the saved connection.'
if [[ "$base_signin" == legacy ]]; then
  { cat "$root/umbreld-cookie"; cat "$root/smartflowsocial-cookie"; printf '\n'; } |
    paste -sd ';' - | sed 's/^/Cookie: /' > "$root/headers"
  old_redirect=$(curl -sS --cacert "$root/umbreld-ca.pem" -H @"$root/headers" \
    -o /dev/null -w '%{redirect_url}' 'https://127.0.0.1:23080/dashboard/analytics')
  test "$old_redirect" = 'https://127.0.0.1:23080/login'
  echo 'The upgrade revoked the legacy session'
else
  analytics 23080
  echo 'The upgrade preserved the previously verified session'
fi

SFS_SIGNIN_GENERATION=patched node "$root/test-proxy.mjs"
node "$root/test-browser.mjs"
node "$root/test-remote-browser.mjs"
analytics 23080
echo 'Security upgrade preserved data and secrets and allowed fresh sign-in'

docker run -d --name smb-fixture --network qual-fixtures -e SMB_FIXTURE_PASSWORD alpine:3.22 sh -ec '
  apk add --no-cache samba
  adduser -D -H sfs
  mkdir -p /backups
  chown sfs:sfs /backups
  printf "%s\n%s\n" "$SMB_FIXTURE_PASSWORD" "$SMB_FIXTURE_PASSWORD" | smbpasswd -s -a sfs
  cat > /etc/samba/smb.conf <<CONF
[global]
server role = standalone server
smb ports = 445
map to guest = Never
[sfs]
path = /backups
read only = no
valid users = sfs
CONF
  exec smbd --foreground --no-process-group'
smb_ready() { docker logs smb-fixture 2>&1 | grep -q 'Added user sfs'; }
retry smb_ready
share_host=$(docker inspect -f '{{with index .NetworkSettings.Networks "qual-fixtures"}}{{.IPAddress}}{{end}}' smb-fixture)
share_args=(--host "$share_host" --share sfs --username sfs --password "$SMB_FIXTURE_PASSWORD")
share=$(client files.addNetworkShare.mutate "${share_args[@]}" | jq -er 'if type=="string" then . else .mountPath end')
client backups.createRepository.mutate --path "$share" --password "$backup_password" > /dev/null
repository=$(client backups.getRepositories.query | jq -er '.[0].id')
client apps.stop.mutate --appId "$app"
client backups.backup.mutate --repositoryId "$repository"
backup=$(client backups.listAllBackups.query | jq -er '.[0].id')
docker stop -t 25 "$guest"

guest=umbrel-restore
boot 33080
restore_share=$(client files.addNetworkShare.mutate "${share_args[@]}" | jq -er 'if type=="string" then . else .mountPath end')
retry client backups.connectToExistingRepository.mutate --path "$restore_share" --password "$backup_password"
client backups.restoreBackup.mutate --backupId "$backup" || true
test "$(docker wait "$guest")" -ge 0
docker start "$guest"
restored_owner() { client user.exists.query | grep -qx true; }
retry restored_owner
client apps.start.mutate --appId "$app"
retry healthy
health | jq -e --arg sha "$SFS_UPGRADE_SHA" 'select(.status=="ok" and .deploymentMode=="self-hosted" and .sourceCommit==$sha)'
assert_fixture
login
analytics 33080
test "$(wallet_keys_fingerprint)" = "$wallet_keys"
wallet_command --verify | jq -e '.current == 1 and .pending == 0 and .unreadable == 0'
echo 'Full backup restored PostgreSQL, Redis, device seed, wallet keys and SmartFlowSocial session on a second native environment'

# Keep the restored guest separate from the fresh installation.
docker stop -t 25 "$guest"
guest=umbrel-fresh
boot 43080
client user.register.mutate --name Qualification --password "$owner_password"
client appStore.addRepository.mutate --url "$store"
install_candidate
if ! client apps.install.mutate --appId "$app"; then
  inside logs --tail 60 "${app}_sfs-postgres_1" || true
  inside logs --tail 30 "${app}_migrate_1" || true
  exit 1
fi
retry healthy
health | jq -e --arg sha "$SFS_UPGRADE_SHA" 'select(.status=="ok" and .deploymentMode=="self-hosted" and .sourceCommit==$sha)'
test "$(inside inspect "${app}_migrate_1" --format '{{.State.ExitCode}}')" = 0
test "$(inside exec "${app}_web_1" id -u)" -ne 0
test "$(inside exec "${app}_worker_1" id -u)" -ne 0
fresh_wallet_keys=$(wallet_keys_fingerprint)
test "$fresh_wallet_keys" != "$wallet_keys"
echo 'Fresh candidate installation and both non-root application processes passed'
