#!/bin/bash
# ============================================================
# Deploiement O2switch (cPanel + Phusion Passenger)
# A executer en SSH depuis la racine de l'application.
#   Usage: ./deploy.sh
# Adapter les 3 variables ci-dessous a votre compte cPanel.
# ============================================================
set -e

CPANEL_USER="${CPANEL_USER:-$(whoami)}"
APP_NAME="${APP_NAME:-buurelec-api}"     # nom du dossier "Application root"
NODE_VERSION="${NODE_VERSION:-22}"       # version choisie dans Setup Node.js App

APP_ROOT="/home/${CPANEL_USER}/${APP_NAME}"
VENV="/home/${CPANEL_USER}/nodevenv/${APP_NAME}/${NODE_VERSION}/bin/activate"

echo "==> Activation de l'environnement Node ($VENV)"
# shellcheck disable=SC1090
source "$VENV"
cd "$APP_ROOT"

echo "==> Recuperation du code"
git pull origin main

echo "==> Installation des dependances"
npm install

# 'postinstall' a ete retire de package.json : sous CloudLinux (o2switch), les scripts de
# cycle de vie npm ne s'executent pas dans le dossier de l'application, et 'prisma generate'
# n'y trouve pas prisma/schema.prisma. On l'appelle donc explicitement, chemin en dur.
echo "==> Generation du client Prisma"
npx prisma generate --schema="$APP_ROOT/prisma/schema.prisma"

echo "==> Application des migrations Prisma"
npx prisma migrate deploy --schema="$APP_ROOT/prisma/schema.prisma"

echo "==> Redemarrage de l'application Passenger"
mkdir -p tmp
touch tmp/restart.txt

echo "==> Deploiement termine."
