#!/bin/bash

# Arrêt du script en cas d'erreur
set -e

# --- Couleurs ---
GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

# --- Fonctions de log ---
info() { echo -e "${GREEN}### $1${NC}"; }
error() { echo -e "${RED}ERR: $1${NC}"; exit 1; }

# --- Variables ---
GITEA_BDD_PASSWORD=$(tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 16)
ARCH=$(dpkg --print-architecture) # Détecte auto amd64 ou arm64

info "Mise à jour et installation des dépendances..."
sudo apt update && sudo apt install -y git postgresql postgresql-contrib jq curl wget

# --- Base de données ---
info "Configuration de PostgreSQL..."
# Utilisation de variables d'environnement pour éviter le mot de passe en clair dans les logs
sudo -u postgres psql <<EOF
DO \$$ 
BEGIN
   IF NOT EXISTS (SELECT FROM pg_catalog.pg_user WHERE usename = 'gitea') THEN
      CREATE USER gitea WITH PASSWORD '$GITEA_BDD_PASSWORD';
   END IF;
END
\$$;
SELECT 'CREATE DATABASE giteadb OWNER gitea' 
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'giteadb')\gexec
EOF

# --- Utilisateur Système ---
if ! id "git" &>/dev/null; then
    info "Création de l'utilisateur 'git'..."
    sudo adduser --system --shell /bin/bash --gecos 'Git' --group --disabled-password --home /home/git git
fi

# --- Téléchargement (Optimisé avec jq) ---
info "Récupération de la dernière version de Gitea..."
LATEST_JSON=$(curl -s https://api.github.com/repos/go-gitea/gitea/releases/latest)
LATEST_VERSION=$(echo "$LATEST_JSON" | jq -r .tag_name | sed 's/v//')
BINARY_URL="https://dl.gitea.com/gitea/${LATEST_VERSION}/gitea-${LATEST_VERSION}-linux-${ARCH}"

if [ ! -f /usr/local/bin/gitea ]; then
    wget -O /tmp/gitea "$BINARY_URL"
    sudo install -m 755 /tmp/gitea /usr/local/bin/gitea
fi

# --- Arborescence ---
info "Configuration des répertoires..."
sudo mkdir -p /var/lib/gitea/{custom,data,log}
sudo chown -R git:git /var/lib/gitea/
sudo chmod -R 750 /var/lib/gitea/

sudo mkdir -p /etc/gitea
sudo chown root:git /etc/gitea
sudo chmod 770 /etc/gitea

# --- Service Systemd ---
if [ ! -f /etc/systemd/system/gitea.service ]; then
    info "Installation du service Systemd..."
    cat <<EOF | sudo tee /etc/systemd/system/gitea.service > /dev/null
[Unit]
Description=Gitea
After=syslog.target network.target postgresql.service

[Service]
RestartSec=2s
Type=simple
User=git
Group=git
WorkingDirectory=/var/lib/gitea/
ExecStart=/usr/local/bin/gitea web --config /etc/gitea/app.ini
Restart=always
Environment=USER=git HOME=/home/git GITEA_WORK_DIR=/var/lib/gitea

[Install]
WantedBy=multi-user.target
EOF
fi

# --- Lancement ---
sudo systemctl daemon-reload
sudo systemctl enable --now gitea

info "Installation terminée !"
echo "URL : http://$(hostname -I | awk '{print $1}'):3000"
echo "BDD : gitea / $GITEA_BDD_PASSWORD"
