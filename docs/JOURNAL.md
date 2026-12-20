# Journal de bord — Yannlo (portfolio, VPS partagé, mail)

> Journal du projet `yannlo.com`. Les mises à jour de GestY sont dans
> `gesty-project/docs/JOURNAL.md`.

## 20/12/2026

### Correction des expéditeurs des mails de contact ✅

- **Incident constaté** : un test du formulaire à 16:43 UTC générait bien
  trois `SendEmailMessage`, consommés immédiatement par le worker, mais
  docker-mailserver les rejetait avec `553 Sender address rejected`.
- **Cause racine** : SMTP est authentifié avec `noreply@yannlo.com`, alors
  que le premier mail utilisait l'adresse du visiteur dans `From` et que les
  deux autres utilisaient `bot@yannlo.com`, identité absente du serveur mail.
- **Correction** : les mails système partent maintenant de
  `noreply@yannlo.com`. L'adresse du visiteur est conservée en `Reply-To`
  sur le mail de contact, ce qui permet d'y répondre sans usurper son
  identité SMTP et sans casser l'alignement SPF/DMARC.
- **Verrouillage** : un test fonctionnel soumet le formulaire et vérifie
  les trois mails ; l'environnement de test utilise Messenger `in-memory`
  et un mailer `null` pour éviter toute dépendance PostgreSQL/SMTP.
- **Messages historiques** : les six messages actuellement en `failed`
  contiennent les anciens en-têtes sérialisés. Les relancer ne les corrigera
  pas ; ils devront être supprimés explicitement ou laissés en l'état, puis
  remplacés par un nouveau test du formulaire.

### Correction du hostname SMTP rendu pour le portfolio ✅

- **Cause du bug mail du 19/12** : `infra/vps/render-envs.sh` générait
  `MAILER_DSN` avec l'hôte Docker `mail`, alors que le certificat STARTTLS
  n'est valable que pour `mail.yannlo.com`. Un nouveau bootstrap ou une
  régénération des secrets pouvait donc réintroduire l'erreur
  `subjectAltName did not match expected name 'mail'`.
- **Correction** : le DSN rendu utilise maintenant
  `mail.yannlo.com:587`, qui reste résolu vers le container mail interne
  grâce à l'alias Docker tout en correspondant au certificat.
- **Verrouillage** : `npm run test:infra` vérifie maintenant explicitement
  que le `.env` rendu utilise ce hostname TLS.
- **État production au moment de la correction** : le worker Messenger
  consomme normalement `async`, sans backlog hors `failed` ; les redémarrages
  horaires correspondent au `--time-limit=3600` configuré. Les trois messages
  historiques en `failed` sont volontairement conservés sans retry.

### Extraction de l'infrastructure yannlo hors de GestY ✅

- **Séparation des responsabilités** : les Compose du portfolio et du mail,
  le snippet Caddy, l'initialisation PostgreSQL `yannlo`, le bootstrap des
  secrets et la sauvegarde associée sont maintenant versionnés dans ce dépôt
  sous `infra/vps/`, au lieu d'être portés par `gesty-project`.
- **Points d'extension mutualisés** : le portfolio s'intègre au noyau via
  `/srv/proxy/sites-enabled/yannlo.caddy`, `/srv/db/init/20-yannlo.sh` et
  `/srv/db/tenants.env`. Le script `render-envs.sh` ajoute le mot de passe
  PostgreSQL sans l'afficher et écrit uniquement les secrets du portfolio.
- **Documentation active** : `docs/DEPLOY.md` décrit le bootstrap, la mise
  à jour production, le mail, les sauvegardes et la migration depuis
  l'ancienne infra centralisée. La migration réelle du VPS reste à exécuter
  pendant une maintenance contrôlée.
- **Vérification** : `npm run test:infra` couvre les Compose, le healthcheck
  du worker Symfony, l'absence de secret interpolé dans le SQL, le rendu des
  environnements et les artefacts attendus par la sauvegarde.

## 18/12/2026

### Production OVH stabilisée ✅

- **Portfolio** : `https://yannlo.com/` répond `302` vers la page
  localisée après redémarrage complet du VPS ; `yannlo-portfolio-1` est
  `healthy` et utilise `restart: unless-stopped`.
- **Worker Messenger** : l'ancien incident `DATABASE_URL` est résolu —
  `php bin/console messenger:consume async --time-limit=3600
  --memory-limit=256M` tourne dans `yannlo-worker-1`. Le faux statut
  Docker `unhealthy` venait du healthcheck FrankenPHP hérité de l'image
  alors que le worker n'expose aucun serveur HTTP ; la configuration
  production désactive maintenant explicitement ce healthcheck.
- **Mail partagé** : docker-mailserver et Roundcube sont actifs ;
  `https://mail.yannlo.com/` répond `200`. SPF, DKIM et DMARC passent
  chez Gmail pour les messages de test. Gmail les classe encore en spam
  à cause de la réputation neuve IP/domaine, sans rejet ni rebond.
- **Sauvegardes** : la base `yannlo`, les données mail, la configuration
  serveur et les releases GestY sont incluses dans
  `/usr/local/sbin/gesty-backup` ; première archive vérifiée le
  18/12/2026 et cron quotidien installé. Le point « sauvegardes non
  documentées » de l'entrée précédente est donc fermé.
- **Redémarrage VPS** : Docker, cron, fail2ban, Caddy, PostgreSQL, le
  mail, Roundcube, le portfolio et les workers repartent automatiquement.

### Reste à surveiller

- Marquer les messages de test comme « Pas de spam » dans Gmail et
  surveiller la réputation des vrais mails transactionnels.
- Vérifier lors d'une prochaine maintenance si l'override fail2ban
  proposé en octobre est toujours souhaité.
- Le dossier local non suivi `repo/` à la racine du clone de travail
  semble être une copie imbriquée accidentelle ; ne pas le committer et
  décider séparément de son nettoyage.

## 22/10/2026

### Portfolio — mises à jour et déploiement ✅

- **Dépendances** (commits du 21/10) : Symfony 8.1, Encore 7, Babel 8, Tailwind 4, ESLint 10 ; Dockerfile ajusté (binaire Composer copié dans l'image FrankenPHP, `templates/` copiés pour que Tailwind scanne les classes).
- **Déploiement VPS** : `/srv/yannlo` (compose `portfolio` + `worker` + Postgres partagé via `/srv/db`), derrière Caddy (`/srv/proxy`). `https://yannlo.com/` répond (302, redirection vers la page localisée — contrôlé le 22/10).
- **Incident `DATABASE_URL`** : le worker redémarrait en boucle car l'URL utilisait le user `postgres` au lieu de `yannlo` (le `postgres` après `@` est le hostname du service Docker, à garder). Correction à faire dans `/srv/yannlo/.env`, puis `docker compose up -d --force-recreate` + `doctrine:migrations:migrate` — **application non vérifiée** (contrôler que `worker` reste `Up` avec `docker compose ps`).
- **Page contact** : coordonnées alignées sur le footer (`+225 07 18 45 1923`, Cocody, Abidjan, Côte d'Ivoire ; `contact@yannlo.com` déjà identique). Les templates étant cuits dans l'image, la mise à jour demande `docker compose build && up -d` sur le VPS.

### Mail — `mail.yannlo.com` (Docker Mailserver + Roundcube) ✅

- Serveur mail auto-hébergé dans `/srv/mail`, partagé avec `gesty-app.com` ; Roundcube sur `https://mail.yannlo.com` (200 le 22/10) ; boîte `contact@yannlo.com`.
- **Incident de connexion** : timeouts Roundcube → Dovecot (`ssl://mail.yannlo.com:993`) sur tous les ports. Cause : **fail2ban DMS** avait banni l'IP du conteneur Roundcube (`172.20.0.3`) et l'IP publique du poste après des échecs de login (`Password mismatch`). Débannies avec `docker exec mail-mail-1 fail2ban-client set dovecot unbanip <IP>`.
- **Config fail2ban par défaut** : `maxretry=6`, `findtime=604800` s, `bantime=604800` s (ban de 7 jours après 6 échecs cumulés sur 7 jours). Proposé : `/srv/mail/data/config/fail2ban-jail.cf` avec `maxretry=10`, `findtime=600`, `bantime=3600`, puis `docker compose -f /srv/mail/docker-compose.yml restart mail`. `ENABLE_FAIL2BAN` reste à `1`.

### Ouvert

- [ ] Confirmer que l'override fail2ban est appliqué sur le VPS.
- [ ] Sauvegardes de la base `yannlo` et des données mail (rien de documenté).
- [ ] Vérifier que les tests (PHPUnit, Jest) et le build passent après les montées de version majeures du 21/10 — non relancés lors de cette mise à jour du journal.
