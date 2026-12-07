# livraison

Mise en ligne automatique, commune à toutes les applications : **une PR fusionnée
sur `main` et la CI verte suffisent, l'application part en ligne toute seule.**

```
fusion sur main ─▶ CI verte ─▶ workflow « livrer » (ce dépôt)
                                   │  git push  ─▶ dépôt nu du serveur
                                   │  ssh « livrer <app> <sha> »
                                   ▼
                      serveur : porte-livraison ─▶ script de déploiement de l'app
                                                   (build, migrations, bascule,
                                                    retour arrière automatique)
```

Ce dépôt est **public** et ne contient **aucun secret** : il est appelé par des
dépôts de plusieurs comptes GitHub (`tc-pierre-rouge`, `scopuroglu`).

## Les pièces

| Fichier | Rôle |
|---|---|
| `.github/workflows/livrer.yml` | Workflow réutilisable : vérifie que le commit est encore le dernier de `main`, le pousse sur le serveur, demande le déploiement, contrôle l'adresse publique. |
| `porte/porte-livraison` | Sur le serveur, la **seule** commande que la clé de livraison peut lancer. Trois demandes : recevoir un push dans un dépôt déclaré, `livrer <app> <sha>`, `etat <app>`. Un déploiement à la fois par serveur (les suivants attendent leur tour). |
| `porte/installer.sh` | Pose la porte (compte `livreur`, clé bridée, sudoers) puis déclare chaque application. |

## Sécurité

- Une **clé SSH par dépôt**, rangée en secret GitHub `LIVRAISON_CLE_SSH` du
  dépôt (plusieurs clés peuvent ouvrir la même porte : `installer.sh cle`). Côté serveur elle est bridée par
  `restrict,command="/usr/local/sbin/porte-livraison"` : ni shell, ni tunnel,
  ni autre commande.
- `livreur` n'a de droits sudo que **comme le propriétaire de chaque application**,
  et seulement pour `git-receive-pack <son dépôt>` et `<son script> <sha>`.
- La clé publique du serveur est **écrite dans le workflow appelant** (`cle_hote`) :
  GitHub ne l'apprend jamais à la première connexion.
- Ce que le script de l'application fait (migrations comprises) reste dans le
  dépôt de l'application, relu dans ses PR.

## Brancher une application

Sur le serveur (une fois) :

```bash
git clone https://github.com/scopuroglu/livraison /tmp/livraison
sudo /tmp/livraison/porte/installer.sh porte "ssh-ed25519 AAAA… livraison-<serveur>"
sudo /tmp/livraison/porte/installer.sh app <nom> <propriétaire> <dépôt nu> <script> [<lien current>]
```

Un second dépôt qui livre sur un serveur déjà équipé a **sa propre clé** (une
clé privée rangée dans GitHub ne se relit plus, donc ne se recopie pas). On
l'ajoute sans toucher aux autres :

```bash
sudo /tmp/livraison/porte/installer.sh cle "ssh-ed25519 AAAA… livraison-<dépôt>"
```

`porte` remplace toutes les clés par une seule ; `cle` en ajoute une, avec la
même bride.

Le script de déploiement de l'application reçoit le commit en argument, doit
être sûr d'être relancé, et sortir en erreur si la version ne répond pas.

Dans le dépôt de l'application : `.github/workflows/livrer.yml`

```yaml
name: Livraison
on:
  workflow_run:
    workflows: ["CI"]
    types: [completed]
    branches: [main]
  workflow_dispatch:
concurrency: { group: livraison, cancel-in-progress: false }
jobs:
  livrer:
    if: github.event_name == 'workflow_dispatch' || (github.event.workflow_run.conclusion == 'success' && github.event.workflow_run.event == 'push')
    uses: scopuroglu/livraison/.github/workflows/livrer.yml@v1
    with:
      serveur: 1.2.3.4
      cle_hote: "ssh-ed25519 AAAA…"
      app: <nom>
      depot: /srv/<app>/depot.git
      sha: ${{ github.event.workflow_run.head_sha || github.sha }}
      url_sante: https://<domaine>/
    secrets:
      cle_ssh: ${{ secrets.LIVRAISON_CLE_SSH }}
```

Et la clé privée, posée par le propriétaire du dépôt lui-même (elle ne passe
par personne d'autre) :

```bash
ssh-keygen -t ed25519 -N "" -C livraison-<serveur> -f /tmp/livraison-cle
gh secret set LIVRAISON_CLE_SSH --repo <compte>/<dépôt> < /tmp/livraison-cle
cat /tmp/livraison-cle.pub   # → installer.sh porte "…"
rm /tmp/livraison-cle
```

## Revenir en arrière

Chaque application garde ses versions précédentes sur le serveur ; son script
accepte `--retour` (pour TCPR : `sudo -u app /srv/pierre-rouge-app/deployer.sh --retour`).
Relancer le workflow « Livraison » à la main (`workflow_dispatch`) livre le
dernier commit de `main`.

## Applications branchées

| Serveur | Application | Dépôt |
|---|---|---|
| TCPR (5.196.4.230) | `pierre-rouge-app` | tc-pierre-rouge/pierre-rouge-saas |
| TCPR (5.196.4.230) | `pierre-rouge-site` | tc-pierre-rouge/pierre-rouge-site |

## Sites livrés par leur hébergeur

Ces sites statiques n'ont pas besoin de la porte : Cloudflare est relié à leur
dépôt GitHub, construit et met en ligne à chaque push sur `main`. Si la
construction échoue, la version précédente reste en ligne.

| Site | Dépôt | Hébergement |
|---|---|---|
| https://clairelegal-psychologue.fr | scopuroglu/clairelegal-psy | Cloudflare Workers (Workers Builds) |
| https://montpellier.tennis | scopuroglu/montpellier-tennis | Cloudflare Pages `montpellier-tennis` |
| https://secondeballe.com | scopuroglu/secondeballe | Cloudflare Pages `secondeballe` |

Pas en ligne, donc non branchés (relevé du 07/12/2026) : `secondeballe-exercices`
(repris dans `secondeballe/apps/app`), `steph-works` (stephane.works pointe encore
sur le parking OVH), `professeur-papa` (application locale).
