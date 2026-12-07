#!/usr/bin/env bash
# Pose (ou met à jour) la porte de livraison sur un serveur. À lancer en root,
# une fois par serveur, puis une fois par application :
#
#   sudo ./installer.sh porte "<clé publique ssh-ed25519 …>"
#   sudo ./installer.sh cle "<clé publique ssh-ed25519 …>"   (clé de plus, sans retirer les autres)
#   sudo ./installer.sh app <nom> <propriétaire> <dépôt nu> <script de déploiement> [<lien version en ligne>]
#   sudo ./installer.sh image <nom> <propriétaire> <commande> [<action>]   (mode image : pas de dépôt nu ;
#        la porte lance « <commande> <action> <sha> », l'image arrive sur son entrée standard)
#   sudo ./installer.sh retirer <nom>
#
# Ce qui est posé :
#   - le compte `livreur` (sans mot de passe, connexion par clé seulement) ;
#   - /usr/local/sbin/porte-livraison (root, 0755) ;
#   - ~livreur/.ssh/authorized_keys : la clé, bridée par `restrict` (ni shell,
#     ni redirection de port, ni agent) et `command=` (seule la porte s'exécute).
#     `porte` REMPLACE le fichier par une seule clé ; `cle` en AJOUTE une, avec
#     la même bride, quand plusieurs dépôts livrent sur le même serveur (une
#     clé par dépôt : une clé privée rangée dans GitHub ne se recopie pas) ;
#   - /etc/livraison/<app>.conf, et /etc/sudoers.d/livraison régénéré à partir
#     de ces fichiers : livreur ne peut agir que comme le propriétaire de chaque
#     app, et seulement pour recevoir un push dans SON dépôt ou lancer SON script.
#     Le fichier sudoers est vérifié par `visudo -c` avant d'être mis en place.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "à lancer en root (sudo)" >&2; exit 1; }

ICI=$(cd "$(dirname "$0")" && pwd)
CONF_DIR=/etc/livraison
SUDOERS=/etc/sudoers.d/livraison

regenerer_sudoers() {
  local tmp; tmp=$(mktemp)
  echo "# Généré par livraison/porte/installer.sh — ne pas modifier à la main." >"$tmp"
  for f in "$CONF_DIR"/*.conf; do
    [[ -e "$f" ]] || continue
    ( PROPRIETAIRE='' DEPOT='' DEPLOYER='' ACTION=''; # shellcheck disable=SC1090
      . "$f"
      cmd="$DEPLOYER${ACTION:+ $ACTION} *"
      if [[ -n "$DEPOT" ]]; then cmd="/usr/bin/git-receive-pack $DEPOT, $cmd"; fi
      echo "livreur ALL=($PROPRIETAIRE) NOPASSWD: $cmd" ) >>"$tmp"
  done
  visudo -cq -f "$tmp" || { echo "⛔ sudoers invalide, rien n'est changé" >&2; rm -f "$tmp"; exit 1; }
  install -m 0440 -o root -g root "$tmp" "$SUDOERS"; rm -f "$tmp"
  echo "✓ $SUDOERS régénéré ($(grep -c '^livreur' "$SUDOERS") application(s))"
}

case "${1:-}" in
  porte)
    cle=${2:?clé publique attendue}
    [[ "$cle" =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+(\ .*)?$ ]] || { echo "⛔ clé ssh-ed25519 attendue" >&2; exit 1; }
    id livreur &>/dev/null || useradd --system --create-home --shell /bin/bash livreur
    passwd -l livreur >/dev/null
    install -m 0755 -o root -g root "$ICI/porte-livraison" /usr/local/sbin/porte-livraison
    install -d -m 0755 -o root -g root "$CONF_DIR"
    install -d -m 0700 -o livreur -g livreur ~livreur/.ssh
    echo "restrict,command=\"/usr/local/sbin/porte-livraison\" $cle" >~livreur/.ssh/authorized_keys
    chown livreur:livreur ~livreur/.ssh/authorized_keys; chmod 0600 ~livreur/.ssh/authorized_keys
    regenerer_sudoers
    echo "✓ porte posée ; clé : ${cle:0:30}…"
    ;;
  cle)
    cle=${2:?clé publique attendue}
    [[ "$cle" =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+(\ .*)?$ ]] || { echo "⛔ clé ssh-ed25519 attendue" >&2; exit 1; }
    f=~livreur/.ssh/authorized_keys
    [[ -f "$f" ]] || { echo "⛔ porte absente : installer.sh porte d'abord" >&2; exit 1; }
    corps=$(cut -d' ' -f1,2 <<<"$cle")
    if grep -qF " $corps" "$f"; then echo "✓ clé déjà présente : ${cle:0:30}…"; exit 0; fi
    echo "restrict,command=\"/usr/local/sbin/porte-livraison\" $cle" >>"$f"
    chown livreur:livreur "$f"; chmod 0600 "$f"
    echo "✓ clé ajoutée ($(grep -c . "$f") clé(s)) : ${cle:0:30}…"
    ;;
  app)
    nom=${2:?nom} prop=${3:?propriétaire} depot=${4:?dépôt} deployer=${5:?script} courante=${6:-}
    [[ "$nom" =~ ^[a-z0-9][a-z0-9-]{0,40}$ ]] || { echo "⛔ nom invalide" >&2; exit 1; }
    id "$prop" &>/dev/null || { echo "⛔ compte $prop inconnu" >&2; exit 1; }
    [[ -d "$depot" ]] || { echo "⛔ dépôt $depot absent" >&2; exit 1; }
    [[ -x "$deployer" ]] || { echo "⛔ script $deployer absent ou non exécutable" >&2; exit 1; }
    for v in "$depot" "$deployer" "$courante"; do
      [[ "$v" =~ ^[A-Za-z0-9/._-]*$ ]] || { echo "⛔ chemin refusé : $v" >&2; exit 1; }
    done
    printf 'PROPRIETAIRE=%s\nDEPOT=%s\nDEPLOYER=%s\nCOURANTE=%s\n' "$prop" "$depot" "$deployer" "$courante" >"$CONF_DIR/$nom.conf"
    chmod 0644 "$CONF_DIR/$nom.conf"
    regenerer_sudoers
    echo "✓ application $nom déclarée"
    ;;
  image)
    nom=${2:?nom} prop=${3:?propriétaire} deployer=${4:?commande} action=${5:-}
    [[ "$nom" =~ ^[a-z0-9][a-z0-9-]{0,40}$ ]] || { echo "⛔ nom invalide" >&2; exit 1; }
    id "$prop" &>/dev/null || { echo "⛔ compte $prop inconnu" >&2; exit 1; }
    [[ -x "$deployer" ]] || { echo "⛔ commande $deployer absente ou non exécutable" >&2; exit 1; }
    [[ "$deployer" =~ ^[A-Za-z0-9/._-]+$ ]] || { echo "⛔ chemin refusé : $deployer" >&2; exit 1; }
    [[ "$action" =~ ^([a-z][a-z-]{0,30})?$ ]] || { echo "⛔ action refusée : $action" >&2; exit 1; }
    printf 'PROPRIETAIRE=%s\nDEPOT=\nDEPLOYER=%s\nACTION=%s\nCOURANTE=\n' "$prop" "$deployer" "$action" >"$CONF_DIR/$nom.conf"
    chmod 0644 "$CONF_DIR/$nom.conf"
    regenerer_sudoers
    echo "✓ application $nom déclarée (mode image : $deployer${action:+ $action} <sha>)"
    ;;
  retirer)
    rm -f "$CONF_DIR/${2:?nom}.conf"; regenerer_sudoers
    ;;
  *)
    sed -n '2,8p' "$0"; exit 1
    ;;
esac
