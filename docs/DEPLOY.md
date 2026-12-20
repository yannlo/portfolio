# Déploiement production — yannlo.com

> Configuration opérationnelle du portfolio et des services personnels
> associés sur le VPS mutualisé. Le noyau reverse proxy/PostgreSQL reste
> fourni par l'infrastructure GestY ; ce dépôt possède uniquement les
> extensions et services propres à `yannlo.com` et au mail.

## Périmètre versionné

| Fichier | Rôle |
|---|---|
| `infra/vps/yannlo/docker-compose.yml` | services `portfolio` et `worker` Symfony |
| `infra/vps/mail/docker-compose.yml` | docker-mailserver et Roundcube |
| `infra/vps/db/init/20-yannlo.sh` | création du rôle et de la base PostgreSQL `yannlo` sur volume vierge |
| `infra/vps/proxy/yannlo.caddy` | routage Caddy de `yannlo.com`, `www.yannlo.com` et `mail.yannlo.com` |
| `infra/vps/render-envs.sh` | bootstrap local des secrets du portfolio et des boîtes mail |
| `infra/vps/backup.sh` | sauvegarde de la base, des données mail et de la configuration associée |
| `infra/vps/tests/test-yannlo-infra.sh` | invariants shell de cette infrastructure |

Les secrets réels, les comptes mail et les données ne sont jamais commités.

## Architecture serveur

| Chemin VPS | Rôle |
|---|---|
| `/srv/yannlo` | `.env`, Compose et clone `repo/` du portfolio |
| `/srv/mail` | docker-mailserver, Roundcube et données mail |
| `/srv/db` | PostgreSQL mutualisé ; `tenants.env` contient `YANNLO_DB_PASSWORD` |
| `/srv/proxy` | Caddy mutualisé ; `sites-enabled/yannlo.caddy` est le point d'injection de ce dépôt |
| `/srv/backups` | sauvegardes locales datées, root `0700` |

Réseaux Docker externes requis : `proxy`, `backend`, `mail`.

Conteneurs attendus :

| Conteneur | Service |
|---|---|
| `yannlo-portfolio-1` | site `yannlo.com` |
| `yannlo-worker-1` | Messenger Symfony ; healthcheck Docker désactivé car aucun HTTP n'est exposé |
| `mail-mail-1` | SMTP/IMAP docker-mailserver |
| `mail-roundcube-1` | webmail Roundcube derrière Caddy |

## Bootstrap initial

Sur un volume PostgreSQL vierge, tous les scripts d'initialisation doivent
être copiés **avant** le premier démarrage de `/srv/db` : PostgreSQL ne les
rejoue jamais sur un volume déjà initialisé.

1. Vérifier que le noyau mutualisé est installé (`/srv/proxy`, `/srv/db`,
   réseaux `proxy`, `backend`, `mail`) et que `/srv/db/tenants.env` existe.
2. Cloner ce dépôt dans `/srv/yannlo/repo`.
3. Copier la configuration runtime :

   ```bash
   cp /srv/yannlo/repo/infra/vps/yannlo/docker-compose.yml /srv/yannlo/docker-compose.yml
   cp /srv/yannlo/repo/infra/vps/mail/docker-compose.yml /srv/mail/docker-compose.yml
   cp /srv/yannlo/repo/infra/vps/db/init/20-yannlo.sh /srv/db/init/20-yannlo.sh
   chmod 755 /srv/db/init /srv/db/init/20-yannlo.sh
   mkdir -p /srv/proxy/sites-enabled
   cp /srv/yannlo/repo/infra/vps/proxy/yannlo.caddy /srv/proxy/sites-enabled/yannlo.caddy
   ```

4. Générer les secrets sans les afficher :

   ```bash
   INFRA_ROOT=/srv bash /srv/yannlo/repo/infra/vps/render-envs.sh
   ```

   Le script ajoute `YANNLO_DB_PASSWORD` à `/srv/db/tenants.env`, écrit
   `/srv/yannlo/.env` et crée les fichiers temporaires
   `/srv/bootstrap-secrets-yannlo.env` et
   `/srv/initial-credentials-yannlo.txt` en `0600`. Copier ces valeurs dans
   le gestionnaire de mots de passe puis supprimer les deux fichiers.
5. Démarrer PostgreSQL si ce n'est pas déjà fait, puis vérifier sans afficher
   de secret que le rôle et la base existent.
6. Démarrer le mail puis créer les boîtes/alias dans docker-mailserver avec
   les mots de passe stockés hors Git. Publier DKIM/SPF/DMARC dans les zones
   DNS concernées.
7. Builder et démarrer le portfolio :

   ```bash
   cd /srv/yannlo
   docker compose build portfolio
   docker compose up -d portfolio worker
   ```

8. Recharger Caddy après l'ajout ou la modification de
   `sites-enabled/yannlo.caddy` :

   ```bash
   docker exec proxy-caddy-1 caddy reload --config /etc/caddy/Caddyfile
   ```

## Mise à jour en production

Déployer un SHA exact de `main`, pas une branche flottante :

```bash
ssh vps_ovh
cd /srv/yannlo/repo
test -z "$(git status --porcelain)"
git fetch origin main
git checkout --detach <MAIN_SHA>

cp infra/vps/yannlo/docker-compose.yml /srv/yannlo/docker-compose.yml
cp infra/vps/proxy/yannlo.caddy /srv/proxy/sites-enabled/yannlo.caddy

cd /srv/yannlo
docker compose build portfolio   # seulement si le code/image change
docker compose up -d portfolio worker
```

Si seul le mail change :

```bash
cp /srv/yannlo/repo/infra/vps/mail/docker-compose.yml /srv/mail/docker-compose.yml
cd /srv/mail
docker compose up -d
```

Si seul le routage change, recharger Caddy après copie du snippet. Si le
script PostgreSQL change, il ne doit être rejoué que par une procédure de
rattrapage manuelle validée : son exécution automatique ne concerne que les
volumes vierges.

## Mail auto-hébergé

Production = docker-mailserver + Roundcube. `mail-mail-1` publie `25`,
`587`, `993` ; Roundcube est exposé en HTTPS par Caddy sur
`mail.yannlo.com`. Les certificats sont ceux émis par Caddy et montés en
lecture seule dans docker-mailserver ; après un renouvellement, le conteneur
mail doit être redémarré pour recharger les fichiers.

SPF, DKIM (`mail._domainkey`) et DMARC doivent exister pour les domaines
servis. Le reverse DNS du VPS pointe vers `mail.yannlo.com`. Les comptes et
alias sont gérés dans docker-mailserver, jamais dans Git.

En cas de ban fail2ban, identifier la jail puis débannir explicitement
l'adresse concernée ; ne pas désactiver fail2ban pour contourner un simple
mot de passe erroné.

## Sauvegardes

`infra/vps/backup.sh` est installé en production sous
`/usr/local/sbin/yannlo-backup` (root `0700`). Il écrit dans
`/srv/backups/<timestamp>/` :

- `yannlo.dump` (`pg_dump -Fc`) ;
- `mail-data.tgz` (boîtes, état et configuration mail) ;
- `yannlo-config.tgz` (`db/tenants.env`, `db/init/20-yannlo.sh`,
  `.env`/Compose du portfolio, snippet Caddy et Compose mail).

Le script accepte `BACKUP_STAMP` pour écrire dans un dossier daté partagé
avec une sauvegarde du noyau lorsqu'une exécution coordonnée est souhaitée.
Rétention actuelle : 14 jours. Cron recommandé dans
`/etc/cron.d/gesty-ovh` :

```cron
18 3 * * * root /usr/local/sbin/yannlo-backup >> /srv/backups/yannlo-backup.log 2>&1
23 3 1 * * root cd /srv/mail && docker compose restart mail >> /srv/backups/mail-restart.log 2>&1
```

Les warnings `socket ignored` de tar pendant la sauvegarde mail sont
attendus : ce sont des sockets Postfix/Amavis non sauvegardables. Les
sauvegardes restent locales au VPS ; une copie externe ou un snapshot OVH
reste recommandé.

## Migration depuis l'ancienne infra centralisée

La production historique copiait ces fichiers depuis `gesty-project`. Pour
basculer sans perdre les secrets existants :

1. Copier les fichiers de ce dépôt dans `/srv/yannlo`, `/srv/mail`,
   `/srv/db/init` et `/srv/proxy/sites-enabled` comme indiqué ci-dessus.
2. Déplacer la ligne `YANNLO_DB_PASSWORD` de `/srv/db/.env` vers
   `/srv/db/tenants.env` sans l'afficher :

   ```bash
   sudo touch /srv/db/tenants.env
   sudo chmod 600 /srv/db/tenants.env
   sudo grep '^YANNLO_DB_PASSWORD=' /srv/db/.env | sudo tee -a /srv/db/tenants.env >/dev/null
   sudo sed -i '/^YANNLO_DB_PASSWORD=/d' /srv/db/.env
   ```

3. Installer `/usr/local/sbin/yannlo-backup` puis mettre à jour le cron.
4. Synchroniser cette bascule avec la mise à jour du Caddyfile noyau qui
   retire les anciens blocs centralisés. Ne pas recharger Caddy entre la
   copie du snippet et le remplacement du Caddyfile noyau : les deux versions
   ne doivent pas être actives avec des blocs dupliqués.
5. Recharger Caddy et recréer uniquement les services dont le Compose a
   changé. Ne pas rejouer `20-yannlo.sh` sur le volume existant si le rôle
   et la base sont déjà présents.

Cette migration de serveur n'est pas exécutée par le commit : elle doit être
faite pendant une maintenance contrôlée.

## Vérification locale

```bash
npm run test:infra
```

Le test vérifie les Compose, le healthcheck du worker, le script
d'initialisation sans secret interpolé, le rendu des fichiers d'environnement
et la présence des artefacts de sauvegarde.
