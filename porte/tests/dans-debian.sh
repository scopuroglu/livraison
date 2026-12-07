#!/usr/bin/env bash
# Banc de la porte (dans un conteneur Debian jetable, lancé par porte/tests/tester-porte.sh) :
# installer.sh pose la porte, déclare une app en mode git ET une app en mode image, puis on
# joue, comme sshd, les demandes reçues par la clé (SSH_ORIGINAL_COMMAND). Dernière ligne = verdict.
set -uo pipefail
ECHECS=0
ok() { echo "  ✓ $*"; }
ko() { echo "  ✗ $*"; ECHECS=$((ECHECS + 1)); }
attendre() { # attendre <code> <libellé> <demande> [fichier d'entrée]
  local attendu="$1" libelle="$2" demande="$3" entree="${4:-/dev/null}"
  su -s /bin/bash livreur -c "SSH_ORIGINAL_COMMAND='$demande' /usr/local/sbin/porte-livraison" <"$entree" >/tmp/sortie 2>&1; local c=$?
  if [ "$c" = "$attendu" ]; then ok "$libelle (code $c)"; else ko "$libelle : code $c, attendu $attendu — $(tail -2 /tmp/sortie | tr '\n' ' ')"; fi
}

apt-get update -qq >/dev/null && apt-get install -y -qq --no-install-recommends sudo git >/dev/null || { echo "⛔ BANC DE LA PORTE ROUGE — sudo/git non installables"; exit 1; }

# Une app en mode git (comme TCPR) et une commande racine en mode image (comme ap-deployer).
useradd --create-home --shell /bin/bash app
install -d -o app -g app /srv/app-git
git init -q --bare /srv/app-git/depot.git && chown -R app:app /srv/app-git/depot.git
cat >/srv/app-git/deployer.sh <<'EOF'
#!/bin/bash
echo "deployer-git $*" >>/tmp/appels-git
EOF
chmod 0755 /srv/app-git/deployer.sh
cat >/usr/local/sbin/faux-deployer <<'EOF'
#!/bin/bash
# Comme ap-deployer : lancé en root, lit le paquet sur l'entrée standard.
echo "faux-deployer uid=$(id -u) $* octets=$(wc -c | tr -d ' ')" >>/tmp/appels-image
[ "$1" = livrer ] || exit 2
EOF
chmod 0755 /usr/local/sbin/faux-deployer
touch /tmp/appels-git /tmp/appels-image; chmod 0666 /tmp/appels-git /tmp/appels-image

I=/livraison/porte/installer.sh
bash "$I" porte "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEssaiEssaiEssaiEssaiEssaiEssaiEssaiEssai banc" >/dev/null && ok "installer.sh porte" || ko "installer.sh porte"
bash "$I" app app-git app /srv/app-git/depot.git /srv/app-git/deployer.sh >/dev/null && ok "installer.sh app (mode git)" || ko "installer.sh app"
bash "$I" image app-image root /usr/local/sbin/faux-deployer livrer >/dev/null && ok "installer.sh image (mode image)" || ko "installer.sh image"
bash "$I" image app-mauvaise root /usr/local/sbin/faux-deployer 'livrer;id' >/dev/null 2>&1 && ko "action avec injection acceptée" || ok "installer.sh image : action avec injection refusée"
grep -q '^livreur ALL=(app) NOPASSWD: /usr/bin/git-receive-pack /srv/app-git/depot.git, /srv/app-git/deployer.sh \*$' /etc/sudoers.d/livraison && ok "sudoers : ligne du mode git inchangée" || ko "sudoers git : $(cat /etc/sudoers.d/livraison)"
grep -q '^livreur ALL=(root) NOPASSWD: /usr/local/sbin/faux-deployer livrer \*$' /etc/sudoers.d/livraison && ok "sudoers : mode image sans git-receive-pack" || ko "sudoers image : $(cat /etc/sudoers.d/livraison)"
grep -q 'restrict,command="/usr/local/sbin/porte-livraison"' ~livreur/.ssh/authorized_keys && ok "clé bridée" || ko "authorized_keys"

echo "── mode git (TCPR) : inchangé"
attendre 0 "livrer app-git" "livrer app-git abcdef0"
grep -q '^deployer-git abcdef0$' /tmp/appels-git && ok "script git appelé avec le seul sha" || ko "appel git : $(cat /tmp/appels-git)"

echo "── mode image"
head -c 5000 /dev/urandom >/tmp/paquet.tar
attendre 0 "livrer app-image, paquet sur l'entrée standard" "livrer app-image abcdef0" /tmp/paquet.tar
grep -q '^faux-deployer uid=0 livrer abcdef0 octets=5000$' /tmp/appels-image && ok "commande lancée en root : « livrer <sha> », paquet transmis entier" || ko "appel image : $(cat /tmp/appels-image)"
attendre 2 "push vers un dépôt vide (mode image) refusé" "git-receive-pack ''"
attendre 2 "push vers un dépôt non déclaré refusé" "git-receive-pack '/srv/autre.git'"
attendre 2 "commit invalide refusé" "livrer app-image abc;id"
attendre 2 "app inconnue refusée" "livrer inconnue abcdef0"
attendre 2 "demande hors liste refusée" "bash -c id"
if su -s /bin/bash livreur -c 'sudo -n /usr/local/sbin/faux-deployer outil x' >/dev/null 2>&1; then ko "sudo direct d'une autre action accepté"; else ok "sudo : seule l'action déclarée passe"; fi
if su -s /bin/bash livreur -c 'sudo -n id' >/dev/null 2>&1; then ko "sudo id accepté"; else ok "sudo id refusé"; fi

if [ "$ECHECS" = 0 ]; then echo "✅ BANC DE LA PORTE VERT"; else echo "⛔ BANC DE LA PORTE ROUGE — $ECHECS échec(s)"; exit 1; fi
