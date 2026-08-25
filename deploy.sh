#!/usr/bin/env bash
# egedi-ci/deploy.sh — az egedi-deploy.sh CI-változata.
#
# Ugyanaz a három védelem, mint a desktop scriptben, de a titkokat egyetlen
# base64 bundle-ből veszi (EGEDI_DEPLOY_BUNDLE secret), és képes ÚJ aloldal-
# mappát létrehozni, ha a projekt ezt kifejezetten kéri (CREATE_SUBDIR=1).
#
# Miért van külön create-kapcsoló: a desktop script azért tagadja meg a nem
# létező mappát, mert egy elgépelt REMOTE_SUBDIR némán új mappát csinálna és
# a deploy "sikeres" lenne, miközben az oldal sehol sincs. Ezt megtartjuk:
# létrehozni csak szándékosan, és csak szigorú névellenőrzés után lehet.
set -euo pipefail

CFG=${EGEDI_PROJECT_CONF:-./deploy.conf}
[ -f "$CFG" ] || { echo "::error::nincs deploy.conf a repo gyökerében"; exit 1; }
# shellcheck disable=SC1090
. "$CFG"

: "${EGEDI_DEPLOY_BUNDLE:?nincs EGEDI_DEPLOY_BUNDLE secret ebben a repóban}"

WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
base64 -d <<< "$EGEDI_DEPLOY_BUNDLE" > "$WORK/bundle.env"
# shellcheck disable=SC1090
. "$WORK/bundle.env"

HOST=${HOST:?a bundle-ben nincs HOST}
PORT=${PORT:-22}
DOCROOT=${DOCROOT:-public}
base64 -d <<< "$SSH_KEY_B64"     > "$WORK/key";  chmod 600 "$WORK/key"
base64 -d <<< "$KNOWN_HOSTS_B64" > "$WORK/kh";   chmod 600 "$WORK/kh"

SRC=${SRC:-.}
PROTECTED=${PROTECTED:-}
EXCLUDES=${EXCLUDES:-}
URL=${URL:-}
PURGE_CACHE=${PURGE_CACHE:-1}
MAX_DELETES=${MAX_DELETES:-20}
CREATE_SUBDIR=${CREATE_SUBDIR:-0}
: "${REMOTE_SUBDIR:?a deploy.conf-ban nincs REMOTE_SUBDIR}"

GO=0; FORCE_DELETES=${FORCE_DELETES:-0}
for a in "$@"; do case "$a" in
  --go) GO=1 ;;
  --force-deletes) FORCE_DELETES=1 ;;
  *) echo "::error::ismeretlen kapcsolo: $a"; exit 2 ;;
esac; done

# --- 1. védelem: a cél sosem lehet maga a dokumentumgyökér -------------------
case "$REMOTE_SUBDIR" in
  ""|"/"|"."|"$DOCROOT"|"$DOCROOT/")
    echo "::error::REMOTE_SUBDIR='$REMOTE_SUBDIR' a dokumentumgyokerre mutat. Egy --delete innen az egesz egedi.art-ot letorolne."; exit 1 ;;
  *..*) echo "::error::a REMOTE_SUBDIR nem tartalmazhat '..'-t"; exit 1 ;;
esac
grep -qE '^[a-z0-9][a-z0-9._/-]{0,60}$' <<< "$REMOTE_SUBDIR" \
  || { echo "::error::REMOTE_SUBDIR='$REMOTE_SUBDIR' nem biztonsagos nev (csak a-z 0-9 . _ - /)"; exit 1; }
REMOTE="$DOCROOT/${REMOTE_SUBDIR%/}/"

[ -d "$SRC" ] || { echo "::error::nincs ilyen forrasmappa: $SRC"; exit 1; }

SSH=(ssh -i "$WORK/key" -o IdentitiesOnly=yes -o BatchMode=yes
     -o UserKnownHostsFile="$WORK/kh" -o StrictHostKeyChecking=yes
     -o ConnectTimeout=20 -p "$PORT")

RSYNC=(rsync -az --delete --chmod=D755,F644
  --exclude='.git/' --exclude='.gitignore' --exclude='.github/'
  --exclude='.claude/' --exclude='.specstory/' --exclude='CLAUDE.md'
  --exclude='deploy.conf' --exclude='node_modules/' --exclude='.env' --exclude='.env.*'
  --exclude='*.pem' --exclude='*.key' --exclude='.DS_Store' --exclude='*:Zone.Identifier'
  --exclude='README.md'
  # A workflow ide klonozza magat a deployert (actions/checkout a workspace-en
  # belulre kenyszerit). Enelkul a sajat scriptunk is felmenne az elo oldalra.
  --exclude='.egedi-ci/')

IFS=',' read -ra EX <<< "$EXCLUDES"
for e in "${EX[@]}"; do [ -n "$e" ] && RSYNC+=(--exclude="$e"); done
IFS=',' read -ra PROT <<< "$PROTECTED"
for p in "${PROT[@]}"; do [ -n "$p" ] && RSYNC+=(--exclude="$p" --exclude="$p/**"); done

echo "==> $SRC  ->  $HOST:$REMOTE"

# --- 2. védelem: a mappának léteznie kell, HACSAK nem kérted a létrehozását --
if ! "${SSH[@]}" "$HOST" "test -d '$REMOTE'"; then
  if [ "$CREATE_SUBDIR" = 1 ]; then
    if [ "$GO" = 1 ]; then
      echo "==> a '$REMOTE' nem letezik — CREATE_SUBDIR=1, letrehozom"
      "${SSH[@]}" "$HOST" "mkdir -p '$REMOTE' && chmod 755 '$REMOTE'"
    else
      echo "==> a '$REMOTE' nem letezik — eles futasnal letrejonne (CREATE_SUBDIR=1)"
      echo "==> proba vege: uj mappahoz nincs mihez hasonlitani."
      exit 0
    fi
  else
    echo "::error::a szerveren nincs '$REMOTE'. Ha UJ aloldal, tedd a deploy.conf-ba: CREATE_SUBDIR=1"; exit 1
  fi
fi
for p in "${PROT[@]}"; do
  [ -z "$p" ] && continue
  "${SSH[@]}" "$HOST" "test -d '$REMOTE$p'" \
    || { echo "::error::a vedett '$REMOTE$p' nincs meg a szerveren. Ne szinkronizalj vakon."; exit 1; }
done

# --- 3. védelem: mindig előbb próba, a törlési lista látszik -----------------
DRY="$WORK/dry"
"${RSYNC[@]}" --dry-run --itemize-changes -e "${SSH[*]}" "$SRC/" "$HOST:$REMOTE" > "$DRY"
DELS=$(grep -c '^\*deleting' "$DRY" || true)
CHANGES=$(grep -cvE '^(\*deleting|$)' "$DRY" || true)
echo "    valtozas: $CHANGES fajl,  torles: $DELS"
[ "$CHANGES" -gt 0 ] && { echo "    --- feltoltesre jelolt ---"; grep -vE '^(\*deleting|$)' "$DRY" | head -40; }
[ "$DELS" -gt 0 ] && { echo "    --- torlesre jelolt ---"; grep '^\*deleting' "$DRY" | head -40; }

for p in "${PROT[@]}"; do
  [ -z "$p" ] && continue
  grep -qE "^\*deleting .*(^|/)$p(/|$)" "$DRY" \
    && { echo "::error::a proba a vedett $p/ mappaba torolne."; exit 1; }
done
if [ "$DELS" -gt "$MAX_DELETES" ] && [ "$FORCE_DELETES" != 1 ]; then
  echo "::error::$DELS torles > MAX_DELETES=$MAX_DELETES. Nezd at a listat, majd inditsd ujra force_deletes=true-val."
  exit 1
fi

if [ "$GO" != 1 ]; then
  echo "==> ez csak proba volt."
  exit 0
fi

"${RSYNC[@]}" -e "${SSH[*]}" "$SRC/" "$HOST:$REMOTE"

# --- utóellenőrzés -----------------------------------------------------------
"${SSH[@]}" "$HOST" "test -d '$REMOTE'" || { echo "::error::'$REMOTE' eltunt a szinkron utan."; exit 1; }
for p in "${PROT[@]}"; do
  [ -z "$p" ] && continue
  "${SSH[@]}" "$HOST" "test -d '$REMOTE$p'" \
    || { echo "::error::a vedett '$REMOTE$p' ELTUNT. Allitsd vissza, mielott barmi mast csinalsz."; exit 1; }
done

if [ "$PURGE_CACHE" = 1 ]; then
  echo "==> Kinsta page cache uriteS"
  "${SSH[@]}" "$HOST" "cd '$DOCROOT' && wp kinsta cache purge --all" >/dev/null 2>&1 \
    || echo "    a cache-urites hibat jelzett — ellenorizd kezzel"
fi

if [ -n "$URL" ]; then
  CODE=$(curl -s -o /dev/null -m 25 -w '%{http_code}' "$URL" || echo 000)
  echo "==> $URL -> $CODE"
  [ "$CODE" = 200 ] || { echo "::error::az elo cim nem 200-at ad ($CODE). A feltoltes megtortent, de nezd meg."; exit 1; }
fi

echo "==> kesz."
