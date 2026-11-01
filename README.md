# egedi-ci

Egyetlen deployer az összes **egedi.art** alprojekthez, GitHub Actionsből —
hogy a feltöltéshez ne kelljen bekapcsolni a desktopot.

```
mobil (Claude Code web / GitHub app)
   └─ git push ──▶ GitHub Actions ──▶ rsync SSH ──▶ Kinsta ──▶ egedi.art/<mappa>/
```

## Új projekt bekötése

A desktopról egyszer, projektenként:

```bash
egedi-ci-onboard.sh <repo-név> <alkönyvtár>
```

Ez beállítja a repo egyetlen secretjét (`EGEDI_DEPLOY_BUNDLE`), és beleírja a
`.github/workflows/deploy.yml`-t meg a `deploy.conf`-ot.

## Amit a projekt repo tart

`.github/workflows/deploy.yml`:

```yaml
name: deploy
on:
  push: { branches: [main] }
  workflow_dispatch:
    inputs:
      dry_run: { type: boolean, default: false }
jobs:
  deploy:
    uses: 0longrun/egedi-ci/.github/workflows/deploy.yml@main
    with:
      dry_run: ${{ inputs.dry_run || false }}
    secrets: inherit
```

`deploy.conf`:

| mező | jelentés |
|---|---|
| `REMOTE_SUBDIR` | **kötelező** — `public/<ez>/` lesz a cél |
| `CREATE_SUBDIR` | `1` = új aloldalnál hozza létre a távoli mappát |
| `SRC` | mit tölt fel (alap: `.`) |
| `PROTECTED` | vesszős lista: távoli mappák, amiket a `--delete` nem ér el |
| `EXCLUDES` | extra rsync-exclude minták |
| `URL` | élő cím, deploy után 200-at kell adnia |
| `PURGE_CACHE` | `1` = Kinsta page cache ürítés (alap) |
| `MAX_DELETES` | ennyi törlés felett megáll (alap: 20) |

### Több alprojekt egy repóban

Ha egy repo több aloldalt szolgál ki, nem muszáj repónként egy `deploy.conf`-ot
tartani: a hívó workflow megmondhatja, melyik konfigot olvassa.

```yaml
    with:
      conf: conf/lassuk.conf
```

Alprojektenként egy hívó workflow és egy konfig kell, a `paths:` szűrővel a
saját mappájára. A konfigot érdemes a feltöltött mappán **kívül** tartani
(pl. `conf/`), így az `rsync` kizárásoktól függetlenül sem kerülhet ki az élő
oldalra. A `concurrency` csoport a konfig nevét is tartalmazza, tehát két külön
aloldal deployja futhat egyszerre — ugyanazé viszont továbbra sem.

## A három védelem

Élő WordPress dokumentumgyökér alá írunk, ezért:

1. `REMOTE_SUBDIR` nem lehet üres, `public`, és nem tartalmazhat `..`-t —
   egy elgépelés különben az egész egedi.art-ot törölné.
2. A távoli mappának léteznie kell. Kivétel: `CREATE_SUBDIR=1`, ekkor
   szándékosan létrehozza — de csak szigorú névellenőrzés után.
3. Előbb mindig próba fut; ha `MAX_DELETES`-nél több törlés jönne, vagy a
   `PROTECTED` mappákba nyúlna, megáll.

Deploy után ellenőrzi, hogy a védett mappák megvannak-e, és hogy az `URL`
tényleg 200-at ad.

## Titkok

Minden a `EGEDI_DEPLOY_BUNDLE` secretben van (base64): `HOST`, `PORT`,
`DOCROOT`, a kitűzött `known_hosts`, és egy **dedikált** ed25519 kulcs
(`github-actions-egedi-deploy`), ami csak erre való. Visszavonás: töröld a
sort a szerver `~/.ssh/authorized_keys`-éből — a desktop deploy attól még megy.

Ez a repo szándékosan **publikus**, mert a hívó repók így érik el a workflowt
külön hozzáférés-beállítás nélkül. Titok nincs benne — csak a script.

## Mobilról, kikapcsolt desktoppal

A feltöltést a GitHub futtatója végzi, ezért a géped állapota közömbös.
Három út, mind működik telefonon:

1. **Claude Code a weben** (`claude.ai/code`) — megnyitod a projekt repóját,
   megkéred, hogy módosítsa a fájlokat és pusholjon. A deploy magától indul.
   A Kinsta-kulcs itt sem kerül a chatbe: a session csak gitbe ír, a titok a
   GitHub Secretsben marad.
2. **GitHub mobilapp / github.dev** — közvetlen fájlszerkesztés, commit a
   `main`-re.
3. **Kézi indítás** — Actions fül → `deploy` → *Run workflow*. Itt kérhetsz
   `dry_run`-t is: megmutatja mi változna, anélkül hogy írna a szerverre.

### Új aloldal telefonról

Ha a szerveren még nincs meg a mappa, a `deploy.conf`-ba kell egy sor:

```
REMOTE_SUBDIR=ujoldal
CREATE_SUBDIR=1
URL=https://egedi.art/ujoldal/
```

Az első sikeres deploy után a `CREATE_SUBDIR=1` sort nyugodtan törölheted —
onnantól visszaáll a szigorúbb "csak létező mappába írok" védelem.

Új *repo* létrehozásához viszont még kell egy egyszeri lépés a desktopról
(`egedi-ci-onboard.sh`), mert a secretet oda kell tenni. Ha ezt is telefonról
akarod, a legegyszerűbb, ha az új aloldalt egy már bekötött repo alkönyvtárába
teszed.

## Ha egyszer csak elromlik

A CI-kulcs a site `~/.ssh/authorized_keys` fájljában van, amit **nem a Kinsta
kezel**. Ha a Kinsta újraépíti a konténert, ez a fájl kiürülhet, és a deploy
`Permission denied`-dal áll meg. Javítás: tedd fel a `ci_key.pub`-ot
MyKinsta → SSH Keys alá (ott tartós), vagy fűzd hozzá újra a fájlhoz.
