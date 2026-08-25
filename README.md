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
