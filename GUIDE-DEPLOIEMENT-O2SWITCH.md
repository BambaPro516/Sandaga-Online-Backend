# Guide pas à pas — Déployer l'API Buurelec sur O2switch

> **Comment utiliser ce guide**
> Chaque étape est numérotée et se termine par un bloc **✅ Vérification**.
> **Ne passez à l'étape suivante que si la vérification est réussie.**
> Si elle échoue, le bloc **🔧 Si ça ne marche pas** juste en dessous vous dit quoi faire.
>
> Cochez les cases `[ ]` au fur et à mesure (dans VS Code, remplacez `[ ]` par `[x]`).

---

## Ce qui a déjà été décidé pour vous

| Sujet | Décision | Pourquoi |
|---|---|---|
| Base de données | **On garde Supabase**, telle quelle | Rien à migrer, aucun risque. Render et O2switch parleront à la même base. |
| Sous-domaine de l'API | `api.sandaga-online.com` | C'est déjà ce qui est autorisé dans votre `CORS_ORIGINS`. |
| Version de Node | **22** | Version LTS stable. Votre `package.json` exige `>= 20`. |
| Dépôt GitHub | `Dimkha516/Buurelec-E-com-Back-O2switch` (public) | Déjà créé et configuré comme `origin`. Public = clonage simple, sans clé SSH. |
| Render | **On n'y touche pas** | Les deux déploiements tourneront en parallèle sur la même base. |

**Point sécurité déjà vérifié :** votre fichier `.env` n'a **jamais** été envoyé sur GitHub
(seul `.env.example` y est). Vos mots de passe sont donc en sécurité malgré le dépôt public.
La règle à ne jamais casser : **le `.env` ne monte jamais dans Git.**

---

## Comment ça marche sur O2switch (à lire une fois, en 2 minutes)

Ce n'est **pas** comme Render. Il n'y a pas de conteneur qui tourne en permanence.

```
   Visiteur                Serveur O2switch
      |                    ┌──────────────────────────────────────┐
      |  https://api...    │  Apache  →  Passenger  →  votre app  │
      +------------------->│  (le      (le lanceur)   (index.js)  │
                           │   portier)                           │
                           └──────────────────────────────────────┘
                                        |
                                        v
                              Supabase (base de données)
```

Trois conséquences importantes :

1. **Le `PORT` ne sert à rien.** Passenger ignore le port et branche l'app sur une "prise" interne.
   Votre `index.js` gère déjà ce cas (lignes 147-155) — vous n'avez rien à modifier.
2. **L'app démarre à la première visite**, puis s'endort après un moment d'inactivité.
   La première requête après une pause est donc lente (2 à 10 secondes). C'est normal.
   On corrigera ça à l'étape 12.
3. **Pas de `pm2`, pas de `npm start`.** Pour redémarrer, on touche un fichier ou on clique
   sur un bouton dans cPanel.

---

## Avant de commencer — ce qu'il vous faut sous la main

- [ ] Vos identifiants **cPanel O2switch** (adresse du panel, utilisateur, mot de passe)
- [ ] Vos identifiants **GitHub**
- [ ] Le fichier `.env` de votre machine, ouvert dans VS Code (on va y copier des valeurs)
- [ ] Savoir **où sont gérés les DNS** du domaine `sandaga-online.com`
      (chez O2switch ? chez un autre bureau d'enregistrement — OVH, Namecheap, Gandi… ?)
- [ ] Un terminal sur votre PC (le terminal de VS Code suffit)

⏱️ **Durée totale estimée : 1h à 1h30** pour une première fois.

---

# ÉTAPE 1 — Vérifier que le code local est bien poussé sur GitHub

**Objectif :** le serveur va télécharger le code depuis GitHub. Il faut donc que GitHub soit à jour.

Dans le terminal VS Code, à la racine du projet :

```bash
git status
```

- Si le message dit `nothing to commit, working tree clean` → parfait, continuez.
- Sinon, envoyez vos modifications :

```bash
git add .
git commit -m "Preparation deploiement O2switch"
git push origin main
```

### ✅ Vérification

Ouvrez dans le navigateur :
👉 https://github.com/Dimkha516/Buurelec-E-com-Back-O2switch

- [x] Je vois bien `index.js`, `package.json`, le dossier `prisma/` et `deploy.sh`
- [x] Je vois `.env.example` mais **PAS** de fichier `.env`

### 🔧 Si ça ne marche pas

> **Vous voyez un fichier `.env` sur GitHub ?** ARRÊTEZ TOUT et dites-le moi.
> Il faudra le retirer de l'historique et changer tous les mots de passe (Supabase, JWT, Brevo).
>
> **`git push` est refusé (`rejected`) ?** Faites d'abord `git pull origin main --rebase`,
> puis retentez le `git push`.

---

# ÉTAPE 2 — Faire pointer `api.sandaga-online.com` vers O2switch

**Objectif :** que l'adresse `api.sandaga-online.com` mène au serveur O2switch.

D'abord, il faut savoir dans quel cas vous êtes.

### 2.a — Trouver l'adresse IP de votre serveur O2switch

1. Connectez-vous à **cPanel**.
2. Dans la colonne de droite, section **Informations générales** (*General Information*),
   repérez **Adresse IP partagée** (*Shared IP Address*).
3. Notez-la, par exemple `109.234.xxx.xxx`.

📝 Mon IP O2switch : `109.234.166.130`

### 2.b — Savoir QUI gère les DNS de `sandaga-online.com`

C'est la question clé, et elle décide de la suite. Dans le terminal de votre PC :

```bash
nslookup -type=NS sandaga-online.com
```

Regardez les noms de serveurs (`nameserver`) affichés :

| Ce que vous voyez | Votre cas | Ce que ça implique |
|---|---|---|
| `ns1.o2switch.net`, `ns2.o2switch.net` (ou `dns1/dns2.o2switch.net`) | **Cas A** — DNS chez O2switch | cPanel créera l'enregistrement `api` tout seul à l'étape 3. Rien de plus à faire. |
| `ns1.vercel-dns.com`, ou ceux d'OVH / Gandi / Namecheap… | **Cas B** — DNS ailleurs | Vous devrez ajouter l'enregistrement `api` à la main, là où sont vos DNS. |

📝 Mon cas : **A** — DNS gérés par O2switch (`ns1.o2switch.net` / `ns2.o2switch.net`).
→ Rien à faire chez un prestataire externe, cPanel s'occupe de l'enregistrement `api`.

**Uniquement si vous êtes en Cas B**, allez sur l'interface qui gère vos DNS et ajoutez :

| Type | Nom / Hôte | Valeur | TTL |
|---|---|---|---|
| `A` | `api` | l'IP O2switch notée en 2.a | 3600 (ou défaut) |

⚠️ Selon l'interface, le champ « Nom » attend soit `api`, soit `api.sandaga-online.com`.
En cas de doute, regardez comment sont écrits les enregistrements déjà présents et imitez-les.

> 🛡️ **Votre frontend Vercel ne risque rien.** Vous ajoutez un enregistrement pour le
> sous-domaine `api` uniquement. Les enregistrements de `sandaga-online.com` et de `www`
> — ceux qui pointent vers Vercel — ne sont pas touchés.

⏳ La propagation DNS prend de **5 minutes à 4 heures**. Soyez patient.

### ✅ Vérification

- [ ] Je sais si je suis en **Cas A** ou en **Cas B**
- [ ] Cas B uniquement : l'enregistrement `A` pour `api` est enregistré chez mon gestionnaire DNS

> ℹ️ Ne testez pas encore `nslookup api.sandaga-online.com` : en Cas A, le sous-domaine
> n'existera qu'après l'étape 3. Le test complet se fait à la fin de l'étape 3.

---

# ÉTAPE 3 — Créer le sous-domaine dans cPanel

**Objectif :** dire à O2switch qu'il doit répondre pour `api.sandaga-online.com`.

### 3.a — Comprendre le piège avant de remplir quoi que ce soit

Dans la section **Domaines** de cPanel, il existe **deux outils différents** qui font
presque la même chose, mais **ne se remplissent pas pareil** :

| Outil | Ce qu'on saisit dans le premier champ |
|---|---|
| **Domaines** (*Domaines configurés*) → « Créer un nouveau domaine » | le nom **complet** : `api.sandaga-online.com` |
| **Sous-domaines** | **uniquement le préfixe** : `api` |

👉 **C'est la cause de l'erreur la plus fréquente ici.** Si vous êtes dans « Sous-domaines »
et que vous tapez le nom complet, cPanel le colle derrière le domaine choisi et vous obtenez
un monstre du type `api.sandaga-online.com.boce8485.odns.fr`.

> 💡 Le champ **Racine du document** est votre témoin : il se remplit tout seul et vous
> montre en direct le nom réel que cPanel s'apprête à créer. **S'il contient `odns.fr`,
> c'est faux — ne validez pas.**

### 3.b — Remplir le formulaire « Sous-domaines »

| Champ | Valeur à mettre | ⚠️ |
|---|---|---|
| **Sous-domaine** | `api` | **Juste `api`**, rien d'autre. Pas le nom complet. |
| **Domaine** (liste déroulante) | `sandaga-online.com` | Il est prérempli sur `boce8485.odns.fr` : **changez-le**. |
| **Racine du document** | laisser ce que cPanel propose | Doit maintenant afficher `api.sandaga-online.com` (ou `public_html/api.sandaga-online.com`). |

Puis cliquez sur **Créer** (*Create*).

**À quoi ressemble un formulaire correct :**

```
Sous-domaine :      [ api                          ]  . [ sandaga-online.com  ▾ ]
Racine du document: [ api.sandaga-online.com       ]
                     ^^^^ pas de "odns.fr" ici : c'est bon signe
```

### 3.c — « Mais `sandaga-online.com` est le domaine de mon frontend Vercel ! »

**Oui, et c'est bien celui-là qu'il faut choisir.** Voici pourquoi c'est sans danger :

- Un nom de domaine se découpe en sous-domaines **indépendants** les uns des autres.
  `sandaga-online.com` et `www.sandaga-online.com` continuent de pointer vers Vercel.
  Vous ne faites qu'**ajouter** une troisième entrée, `api.`, qui pointe vers O2switch.
- Vous ne modifiez, ne supprimez et ne redirigez **aucun** enregistrement existant.
- Résultat final voulu :

```
sandaga-online.com          →  Vercel     (votre site, inchangé)
www.sandaga-online.com      →  Vercel     (inchangé)
api.sandaga-online.com      →  O2switch   (nouveau : votre API)
```

> ❌ **Ne choisissez PAS `boce8485.odns.fr`.** C'est le domaine technique par défaut de
> votre compte O2switch. Ça marcherait techniquement, mais votre API serait joignable sur
> `api.boce8485.odns.fr` — une adresse qui n'est pas dans votre `CORS_ORIGINS`, et que vos
> utilisateurs verraient. Ce n'est pas ce qu'on veut.

### 3.d — Ne pas mettre le code dans ce dossier

> 🛑 **Très important pour la suite :** le dossier créé ici (`api.sandaga-online.com`)
> **ne contiendra PAS votre code**. Il ne recevra qu'un petit fichier de configuration
> généré automatiquement par O2switch.
> Le code ira dans un **autre** dossier, `buurelec-api` (étape 4). C'est volontaire :
> si l'application s'arrête un jour, personne ne pourra télécharger vos fichiers source
> depuis le web.

📝 Mon utilisateur cPanel : `boce8485`

### ✅ Vérification

1. Dans cPanel → **Domaines**, la liste doit contenir une ligne `api.sandaga-online.com`
   (et **non** `api.sandaga-online.com.boce8485.odns.fr`).

2. Dans le terminal de votre PC :

```bash
nslookup api.sandaga-online.com
```

- [ ] La ligne `api.sandaga-online.com` apparaît dans cPanel, correctement orthographiée
- [ ] `nslookup` renvoie bien `109.234.166.130`
- [ ] Dans le navigateur, `http://api.sandaga-online.com` donne une réponse quelconque
      (page vide, « Index of / », erreur 403 ou 404 — peu importe). L'important est qu'Apache
      réponde, et **pas** « site introuvable ».

3. Vérifiez enfin que rien n'a bougé côté frontend :

- [ ] `https://sandaga-online.com` s'affiche toujours normalement

### 🔧 Si ça ne marche pas

> **J'ai déjà validé avec le mauvais nom (`...odns.fr`) !**
> Aucun problème, rien n'est cassé. Allez dans **Domaines**, supprimez l'entrée erronée
> (bouton **Supprimer** / *Remove* sur sa ligne), puis recommencez l'étape 3.b.
> Supprimez aussi le dossier vide correspondant dans le **Gestionnaire de fichiers**.
>
> **`sandaga-online.com` n'apparaît pas dans la liste déroulante ?**
> Le domaine n'est pas rattaché à votre compte O2switch. Il faut d'abord l'ajouter :
> **Domaines** → **Créer un nouveau domaine** → saisir `sandaga-online.com`.
> ⚠️ Dans ce cas précis, **prévenez-moi avant de valider** : selon la façon dont vos DNS
> sont configurés, cette opération peut demander des précautions pour ne pas perturber Vercel.
>
> **cPanel refuse : « domaine déjà existant » ?** Il est peut-être déjà créé lors d'un essai
> précédent. Vérifiez la liste dans **Domaines** avant de recréer.
>
> **`nslookup` répond `Non-existent domain` ?**
> - Cas A (DNS chez O2switch) : attendez 10-15 minutes, la zone vient d'être modifiée.
> - Cas B (DNS ailleurs) : l'enregistrement `A` de l'étape 2.b n'est pas en place ou pas
>   encore propagé. Vérifiez sur https://dnschecker.org.
>
> **`nslookup` renvoie l'IP de Vercel au lieu de `109.234.166.130` ?**
> Un enregistrement `api` (souvent un `CNAME` vers Vercel) existe déjà et prend le dessus.
> Supprimez-le chez votre gestionnaire DNS, ne gardez que le `A` vers O2switch.

---

# ÉTAPE 4 — Récupérer le code sur le serveur

**Objectif :** copier votre dépôt GitHub dans un dossier du serveur.

Votre dépôt étant **public**, c'est le cas le plus simple : pas de clé SSH à configurer.

1. cPanel → section **Fichiers** → **Contrôle de version Git™** (*Git™ Version Control*)
2. Cliquez sur **Créer** (*Create*)
3. Activez l'interrupteur **Cloner un dépôt** (*Clone a Repository*)
4. Remplissez :

| Champ | Valeur à saisir |
|---|---|
| **URL de clonage** | `https://github.com/Dimkha516/Buurelec-E-com-Back-O2switch.git` |
| **Chemin du dépôt** | `/home/boce8485/buurelec-api` |
| **Nom du dépôt** | `buurelec-api` |

> 🚨 **Piège n°1 de cette étape.** Dès que vous saisissez l'URL de clonage, cPanel
> **préremplit tout seul** le chemin du dépôt avec :
> `/home/boce8485/repositories/Buurelec-E-com-Back-O2switch`
>
> **Effacez cette proposition** et remplacez-la par `/home/boce8485/buurelec-api`.
>
> Pourquoi c'est important : le dossier choisi ici doit être **exactement** celui que vous
> déclarerez comme *Application root* à l'étape 5, et c'est aussi celui que
> [deploy.sh](deploy.sh) utilise par défaut (`APP_NAME=buurelec-api`). Si les deux ne
> correspondent pas, `npm install` échouera à l'étape 7 avec
> `Could not read package.json`.

5. Cliquez sur **Créer** (*Create*)

⏳ Le clonage prend quelques secondes.

### ✅ Vérification

1. cPanel → **Gestionnaire de fichiers** (*File Manager*)
2. Naviguez jusqu'à `/home/boce8485/buurelec-api`

- [x] Je vois `index.js`, `package.json`, `deploy.sh` et le dossier `prisma`
- [ ] Il n'y a **pas** de dossier `node_modules` (normal, on l'installera à l'étape 7)

### 🔧 Si ça ne marche pas

> **« Le chemin existe déjà » ?** Un dossier `buurelec-api` est déjà là. Supprimez-le
> depuis le Gestionnaire de fichiers, puis recommencez.
>
> **Erreur d'authentification ?** Vérifiez l'URL — elle doit finir par `.git` et commencer
> par `https://` (pas `git@`).

---

# ÉTAPE 5 — Créer l'application Node.js

**Objectif :** dire à O2switch « lance ce code avec Node 22 sur ce domaine ».

1. cPanel → section **Logiciel** → **Setup Node.js App**
   (parfois affiché « Configurer une application Node.js »)
2. Cliquez sur **Create Application**
3. Remplissez **exactement** ceci :

| Champ | Valeur |
|---|---|
| **Node.js version** | `22.x` (prenez la plus récente qui commence par 22) |
| **Application mode** | `Production` |
| **Application root** | `buurelec-api` |
| **Application URL** | `api.sandaga-online.com` (choisissez-le dans la liste déroulante) |
| **Application startup file** | `index.js` |

> 🚨 **Piège n°2 : l'`Application root` doit être le dossier du code cloné à l'étape 4**,
> c'est-à-dire `buurelec-api`. Ne mettez **pas** le nom du dépôt GitHub
> (`Buurelec-E-com-Back-O2switch`) : cPanel créerait un dossier vide de ce nom, y placerait
> un `index.js` bidon, et `npm install` ne trouverait aucun `package.json`.
>
> ⚠️ Saisissez juste `buurelec-api`, sans `/home/...` devant. cPanel complète tout seul.
>
> ⚠️ **Application mode = Production** est important : cela définit `NODE_ENV=production`.

4. Cliquez sur **CREATE**

5. **Notez la commande d'activation.** Une fois l'app créée, cPanel affiche en haut une
   phrase du type « Pour entrer dans l'environnement virtuel, exécutez la commande : … ».
   La commande, c'est **uniquement la partie qui commence par `source`** :

```
source /home/boce8485/nodevenv/buurelec-api/22/bin/activate && cd /home/boce8485/buurelec-api
```

> ⚠️ Ne recopiez **pas** la phrase française qui précède, et ne coupez **pas** la fin
> (`&& cd /home/...`). Ces deux erreurs provoquent le message
> `Could not read package.json` à l'étape 7.

📝 Ma commande d'activation (de `source` jusqu'à la fin, rien de plus) :

```
source /home/boce8485/nodevenv/buurelec-api/22/bin/activate && cd /home/boce8485/buurelec-api
```

### ✅ Vérification

- [x] L'application apparaît dans la liste avec le statut **Started** (démarrée)
- [x] J'ai copié la commande d'activation

### 🔧 Si ça ne marche pas

> **`api.sandaga-online.com` n'apparaît pas dans la liste déroulante ?**
> Le sous-domaine n'est pas créé. Retournez à l'étape 3.
>
> **La version 22 n'est pas proposée ?** Prenez la version la plus haute disponible
> à partir de 20. N'allez pas en dessous de 20.

---

# ÉTAPE 6 — Créer le fichier `.env` sur le serveur

**Objectif :** donner à l'application ses mots de passe et sa configuration.
C'est **l'étape la plus importante et la plus délicate**. Prenez votre temps.

### 6.a — Préparer le contenu

Ouvrez votre `.env` local dans VS Code. ⚠️ **Attention :** votre `.env` local contient
**plusieurs fois** certaines clés (`DATABASE_URL` deux fois, `EMAIL_FROM` trois fois),
parce qu'il sert à la fois au local et à la production. **Le fichier du serveur, lui,
doit être propre : une seule ligne par clé.**

Voici le modèle exact à créer. Remplacez chaque `<<< ... >>>` par la vraie valeur.

```bash
NODE_ENV=production
PORT=5000
BACKEND_BASIC_URL=/api/v1

# --- Base de données Supabase ---
# Reprenez les lignes de votre .env local qui contiennent "pooler.supabase.com"
# (PAS celles avec "localhost")
DATABASE_URL="<<< votre URL Supabase en :6543 avec ?pgbouncer=true >>>"
DIRECT_URL="<<< votre URL Supabase en :5432 >>>"

# --- Authentification ---
JWT_SECRET=<<< la même valeur que sur Render >>>
JWT_EXPIRE=24h
JWT_REFRESH_EXPIRE=30d

# --- CORS : les sites autorisés à appeler l'API ---
CORS_ORIGINS="https://sandaga-online.com,https://www.sandaga-online.com,https://buurelec-e-com-front.vercel.app"

# --- Emails (Brevo) ---
BREVO_API_KEY=<<< votre clé Brevo >>>
EMAIL_FROM=<<< l'adresse expéditrice validée dans Brevo >>>

# --- Géocodage (OpenStreetMap / Nominatim) ---
GEOCODER_USER_AGENT=buurelec-api
GEOCODER_EMAIL=<<< une adresse email de contact valide >>>

# --- Pagination ---
DEFAULT_PAGE_SIZE=20
MAX_PAGE_SIZE=100
```

**Points d'attention :**

- 🔑 `JWT_SECRET` doit être **identique à celui de Render** si vous voulez que les
  utilisateurs déjà connectés restent connectés quand vous basculerez le frontend.
- 🌐 `CORS_ORIGINS` : j'ai retiré `http://localhost:5173` (inutile en production).
  Aucun espace après les virgules.
- 📧 `GEOCODER_EMAIL` était **vide** dans votre `.env` local. Nominatim exige une adresse
  de contact et peut bloquer les requêtes sans. Mettez-en une réelle.
- 🔕 Pas besoin de `RESEND_API_KEY` : ce module n'est pas utilisé par le code
  (`mailService.js` passe par Brevo).

### 6.b — Créer le fichier sur le serveur

1. cPanel → **Gestionnaire de fichiers**
2. Allez dans `/home/boce8485/buurelec-api`
3. En haut à gauche : **Paramètres** (*Settings*) → cochez **Afficher les fichiers cachés**
   (*Show Hidden Files*) → **Enregistrer**. Sans ça, vous ne verrez jamais les fichiers
   commençant par un point.
4. Cliquez sur **+ Fichier** (*+ File*), nommez-le `.env` (avec le point), puis **Créer**
5. Clic droit sur `.env` → **Modifier** (*Edit*) → confirmez si une fenêtre d'encodage
   s'ouvre → collez votre contenu → **Enregistrer** (*Save Changes*)

### 6.c — Protéger le fichier

Clic droit sur `.env` → **Permissions** (*Change Permissions*) :
cochez uniquement **Lecture** et **Écriture** pour **Utilisateur** (*User*).
Le champ numérique doit afficher **0600**.

### ✅ Vérification

- [x] Le fichier `.env` existe dans `/home/boce8485/buurelec-api`
- [x] Ses permissions sont `0600`
- [x] Aucune ligne ne contient encore `<<<` ou `>>>`
- [x] Aucune clé n'apparaît deux fois
- [x] `DATABASE_URL` et `DIRECT_URL` contiennent `pooler.supabase.com` (et non `localhost`)

### 🔧 Si ça ne marche pas

> **Le fichier `.env` est invisible après création ?** Vous avez oublié « Afficher les
> fichiers cachés » (point 3).
>
> **Le Gestionnaire de fichiers refuse le nom `.env` ?** Créez-le en SSH à l'étape 7 avec
> l'éditeur `nano` — je vous montre comment dans le bloc dépannage en fin de guide.

---

# ÉTAPE 7 — Installer les dépendances (en SSH)

**Objectif :** télécharger les librairies et générer le client Prisma.

> 💡 **Préférez un vrai client SSH au Terminal de cPanel.** Le Terminal de cPanel a des
> limites de mémoire plus serrées et `npm install` s'y fait parfois tuer en cours de route.
> Ce n'est toutefois qu'une préférence : en cas de blocage SSH, le Terminal fait l'affaire
> (voir 7.b-bis).

### 7.a — Autoriser votre adresse IP (à faire AVANT toute tentative de connexion)

> 🚧 **Chez O2switch, le SSH est bloqué par défaut par le pare-feu.** Tant que votre
> adresse IP n'est pas en liste blanche, toute tentative de connexion se terminera par
> `Connection timed out`. Ce n'est pas une erreur de votre part.

1. cPanel → section **Sécurité** → **Autorisation SSH** (*SSH Authorization*)
2. L'outil affiche votre adresse IP publique actuelle
3. Cliquez sur le bouton pour l'**ajouter à la liste blanche** (« Autoriser » / *Add*)
4. Attendez **1 à 2 minutes** que le pare-feu prenne en compte la règle

> ℹ️ **Bon à savoir :**
> - Vous avez droit à **5 autorisations IP** par compte cPanel.
> - Si votre connexion Internet a une **IP dynamique** (cas de la plupart des box), elle
>   changera au prochain redémarrage de votre box et vous devrez refaire cette manipulation.
>   Pour éviter ça, O2switch accepte aussi un nom **DynDNS** (no-ip.com par exemple).

### 7.b — Se connecter en SSH

Dans le terminal de VS Code sur votre PC :

```bash
ssh boce8485@houx.o2switch.net
```

Le port est le **22** (standard, rien à préciser). L'identifiant et le mot de passe sont
**exactement ceux de cPanel**.

> À la première connexion, une question `Are you sure you want to continue connecting?`
> apparaît : répondez `yes`.
> En tapant le mot de passe, **rien ne s'affiche à l'écran** — c'est normal, tapez et validez.

### ✅ Vérification

- [x] L'invite de commande a changé et ressemble à `boce8485@houx [~]#`

### 🔧 Si ça ne marche pas

> **`Connection timed out` ?** Dans 95 % des cas, l'IP n'est pas (ou plus) autorisée.
> Retournez en 7.a : l'outil affichera votre IP actuelle — comparez-la à celle déjà
> autorisée, elle a peut-être changé. Attendez 2 minutes après l'ajout.
>
> **`Permission denied` ?** Là, l'IP est bien autorisée (le serveur vous répond !), c'est
> le mot de passe qui est refusé. Utilisez bien celui de cPanel.
>
> **Ça ne passe toujours pas ?** Certains réseaux (entreprise, école, certains partages de
> connexion mobile) bloquent le port 22 en sortie. Testez avec un autre réseau, ou
> **utilisez le Terminal cPanel** — voir 7.b-bis juste en dessous.

### 7.b-bis — Solution de repli : le Terminal cPanel

Si le SSH refuse obstinément de fonctionner, vous n'êtes pas bloqué :

cPanel → section **Avancé** → **Terminal**

C'est le même shell, dans le navigateur, sans autorisation d'IP à faire. Toutes les commandes
des étapes 7 et 8 y fonctionnent à l'identique.

> ⚠️ Seule réserve : le Terminal cPanel a des limites de mémoire plus serrées, et
> `npm install` peut s'y faire tuer en cours de route (message `Killed`). Si ça arrive,
> relancez simplement la commande — elle reprend là où elle en était et finit
> généralement au 2ᵉ ou 3ᵉ essai.

### 7.c — Activer l'environnement Node

Une fois connecté (par SSH ou par le Terminal cPanel), collez la commande d'activation
notée à l'étape 5 :

```bash
source /home/boce8485/nodevenv/buurelec-api/22/bin/activate && cd /home/boce8485/buurelec-api
```

> ⚠️ **Collez la ligne en entier**, de `source` jusqu'au dernier caractère. La partie
> `&& cd ...` est indispensable : sans elle, le script `activate` vous laisse dans
> `nodevenv/buurelec-api/22/lib`, et `npm` cherchera le `package.json` là-bas.

Deux contrôles avant d'installer :

```bash
node -v   # doit afficher v22.x.x
pwd       # doit afficher /home/boce8485/buurelec-api
ls package.json
```
   
- `node -v` en v22 → l'environnement est activé.
- `pwd` **et** `ls package.json` qui répondent → vous êtes au bon endroit.

Si `pwd` affiche autre chose (par exemple un chemin contenant `nodevenv`), lancez
simplement :

```bash
cd /home/boce8485/buurelec-api
```

### 7.d — Installer

```bash
npm install
```

⏳ **2 à 5 minutes.** Beaucoup de texte va défiler, c'est normal.

Puis, **dans un second temps**, générez le client Prisma :

```bash
npx prisma generate
```

→ doit afficher `✔ Generated Prisma Client`.

> ℹ️ **Pourquoi deux commandes ?** À l'origine, `package.json` déclenchait
> `prisma generate` automatiquement via un script `postinstall`. Ça ne fonctionne pas sur
> O2switch : l'environnement Node de CloudLinux exécute les scripts npm depuis
> `~/nodevenv/buurelec-api/22/lib` (où `node_modules` est un lien symbolique) et non depuis
> le dossier de l'application — `prisma` n'y trouve donc pas `prisma/schema.prisma`.
> Le `postinstall` a été retiré de ce dépôt et l'appel est désormais explicite, ici comme
> dans [deploy.sh](deploy.sh).
>
> ⚠️ Conséquence pour le développement en local : après un `npm install`, lancez
> `npm run prisma:generate` — ce n'est plus automatique.

### ✅ Vérification

```bash
ls node_modules/.prisma/client
```

- [ ] La commande affiche des fichiers (dont un `.node` assez gros)
- [ ] `npm install` s'est terminé sans ligne rouge `ERR!`
- [ ] `npx prisma generate` a affiché `✔ Generated Prisma Client`

### 🔧 Si ça ne marche pas

> **Le processus s'arrête avec `Killed` ?** C'est la limite mémoire. Retentez la commande —
> souvent ça passe au 2ᵉ essai. Sinon : `npm install --no-audit --no-fund`.
> Si ça bloque toujours, ouvrez un ticket O2switch en demandant une hausse temporaire
> des limites LVE pour un `npm install`.
>
> **`prisma: command not found` ?** Vous avez oublié la commande d'activation (7.c).
>
> **`npm: command not found` ?** Idem, l'environnement Node n'est pas activé.
>
> **`Could not read package.json: ENOENT` ?** Voir la fiche 7.e juste en dessous.
>
> **`Could not find Prisma Schema that is required for this command` ?**
> Même cause, symptôme différent : `prisma generate` cherche `./prisma/schema.prisma`
> **relativement au dossier courant**, et vous n'étiez pas dans le dossier du code.
> Correction :
>
> ```bash
> cd /home/boce8485/buurelec-api
> npx prisma generate
> ```
>
> Si l'erreur persiste malgré tout, forcez le chemin absolu — cette forme marche depuis
> n'importe quel dossier :
>
> ```bash
> npx prisma generate --schema=/home/boce8485/buurelec-api/prisma/schema.prisma
> ```
>
> ℹ️ Les dépendances, elles, ont bien été installées avant l'échec : inutile de tout
> refaire. Vérifiez avec `ls node_modules | wc -l` (attendu : plus d'une centaine).

### 7.e — Réparer un décalage de dossiers (`Could not read package.json`)

Cette erreur veut dire une seule chose : **`npm` n'est pas dans le dossier du code**.
Il y a trois dossiers qu'on confond facilement :

| Chemin | Ce qu'il doit contenir |
|---|---|
| `~/buurelec-api` | 🟢 **le code** : `package.json`, `index.js`, `src`, `prisma`, `.env` |
| `~/nodevenv/buurelec-api/22/` | ⚙️ l'environnement Node géré par cPanel — **on n'y touche jamais** |
| `~/api.sandaga-online.com` | 🌐 la racine web : uniquement un `.htaccess` |

Commencez par localiser le vrai code :

```bash
ls ~/*/package.json ~/repositories/*/package.json 2>/dev/null
```

**Cas fréquent — le code est dans `~/repositories/…`** (c'est le chemin que cPanel
préremplit à l'étape 4) alors que l'*Application root* pointe ailleurs.
Voici la réparation complète, dans cet ordre :

```bash
cd ~

# 1) Vérifier que le vrai code est bien là
ls repositories/Buurelec-E-com-Back-O2switch/package.json

# 2) Sauvegarde de securite du .env (au cas ou)
cp Buurelec-E-com-Back-O2switch/.env ~/env-prod-sauvegarde.txt

# 3) Deplacer le depot vers le nom attendu par le guide et par deploy.sh
mv repositories/Buurelec-E-com-Back-O2switch buurelec-api

# 4) Remettre le .env dans le dossier du code
mv Buurelec-E-com-Back-O2switch/.env buurelec-api/.env
chmod 600 buurelec-api/.env

# 5) Mettre l'ancien app root de cote (reversible : on ne supprime rien)
mv Buurelec-E-com-Back-O2switch ancien-app-root-a-supprimer

# 6) Controle
ls -a buurelec-api
```

À l'issue du point 6 vous devez voir : `.env`, `.git`, `index.js`, `package.json`,
`deploy.sh`, `prisma`, `src`.

Ensuite, **corrigez l'application dans cPanel** → **Setup Node.js App** → crayon ✏️ :

| Champ | Valeur |
|---|---|
| **Application root** | `buurelec-api` |
| **Application URL** | `api.sandaga-online.com` |
| **Application startup file** | `index.js` |
| **Application mode** | `Production` |

Enregistrez (**Save**). cPanel recrée l'environnement au nouveau chemin.

Vérifiez que cPanel n'a pas écrasé votre `index.js` par son fichier de démonstration :

```bash
head -3 ~/buurelec-api/index.js
```

Vous devez voir `// Dependances require:` et `const express = require("express");`.
Si ce n'est pas le cas, restaurez-le depuis Git :

```bash
cd ~/buurelec-api && git checkout -- index.js
```

Reprenez enfin en 7.c avec la **nouvelle** commande d'activation :

```bash
source /home/boce8485/nodevenv/buurelec-api/22/bin/activate && cd /home/boce8485/buurelec-api
```

> 🧹 Une fois tout le guide terminé et l'API fonctionnelle, vous pourrez supprimer
> `~/ancien-app-root-a-supprimer` et `~/env-prod-sauvegarde.txt`. Pas avant.

---

# ÉTAPE 8 — Vérifier la connexion à Supabase

**Objectif :** s'assurer que le serveur O2switch arrive bien à joindre votre base.

Toujours en SSH, dans le même terminal :

```bash
cd /home/boce8485/buurelec-api
npx prisma migrate status
```

> ⚠️ Le `cd` n'est pas décoratif : **toutes** les commandes `prisma` cherchent le schéma
> et lisent le `.env` relativement au dossier courant. Prenez l'habitude de vérifier avec
> `pwd` avant chaque commande `prisma`.

### ✅ Vérification

- [ ] Le message affiche `Database schema is up to date!`
      (ou la liste des 6 migrations toutes marquées comme appliquées)

C'est le résultat attendu : la base Supabase contient déjà tout, puisqu'elle est partagée
avec Render. **Vous n'avez donc rien à migrer.**

Si — et seulement si — le message indique des migrations *non appliquées*, lancez :

```bash
npx prisma migrate deploy
```

> 🛑 **INTERDIT sur le serveur :** `prisma migrate dev`, `prisma db push`,
> et `npm run prisma:seed`. Ces commandes peuvent **effacer ou écraser vos données
> de production**, qui sont aussi celles utilisées par Render.

### 🔧 Si ça ne marche pas

> **`Can't reach database server` ?**
> 1. Relisez `DATABASE_URL` et `DIRECT_URL` dans le `.env` : une lettre en trop dans le mot
>    de passe suffit à tout casser.
> 2. Si le mot de passe contient des caractères spéciaux (`@`, `#`, `/`, `:`), ils doivent
>    être encodés (`@` → `%40`, `#` → `%23`). Dites-le moi si c'est le cas.
> 3. Vérifiez dans le tableau de bord Supabase que le projet n'est pas en pause
>    (les projets gratuits s'arrêtent après 7 jours d'inactivité).
>
> **`Environment variable not found: DATABASE_URL` ?** Le `.env` n'est pas au bon endroit
> ou mal nommé. Faites `cat .env | head -5` pour vérifier qu'il est bien lu.

---

# ÉTAPE 9 — Démarrer l'application

**Objectif :** lancer l'API pour de bon.

1. Retournez dans cPanel → **Setup Node.js App**
2. Sur la ligne de votre application, cliquez sur le crayon ✏️ (*Edit*)
3. Cliquez sur le bouton **RESTART**

### ✅ Vérification

Ouvrez dans votre navigateur :
👉 **http://api.sandaga-online.com/health**

- [ ] La page affiche quelque chose comme :

```json
{"status":"ok","env":"production","uptime":1.23}
```

🎉 **Si vous voyez ça, votre API tourne sur O2switch.**

⏳ La toute première visite peut prendre **10 à 30 secondes** (Passenger démarre l'app).
Rechargez une fois si le navigateur semble bloqué.

### 🔧 Si ça ne marche pas

> **Erreur 503 « Service Unavailable » ou page d'erreur Passenger ?**
> L'application a planté au démarrage. Le journal vous dira pourquoi.
> En SSH :
>
> ```bash
> tail -n 50 /home/boce8485/buurelec-api/stderr.log
> ```
>
> Si ce fichier n'existe pas, cherchez le journal indiqué dans **Setup Node.js App**
> (champ *Passenger log file*), ou :
>
> ```bash
> ls -la /home/boce8485/buurelec-api/logs/
> ```
>
> Erreurs fréquentes et leur cause :
> | Message dans le log | Cause |
> |---|---|
> | `Cannot find module '...'` | `npm install` incomplet → refaites l'étape 7 |
> | `PrismaClientInitializationError` | Mauvaise `DATABASE_URL` → étape 6 |
> | `@prisma/client did not initialize` | `prisma generate` n'a pas tourné → `npx prisma generate` puis RESTART |
> | `EADDRINUSE` | Rare ici, faites simplement RESTART |
>
> **Page blanche ou « Index of / » ?** L'*Application URL* de l'étape 5 ne pointe pas sur
> le bon domaine. Rééditez l'application.
>
> **Erreur 404 sur `/health` ?** Vérifiez le champ *Application startup file* : il doit être
> `index.js`, exactement.

---

# ÉTAPE 10 — Activer le HTTPS

**Objectif :** passer de `http://` à `https://` (obligatoire, votre frontend est en HTTPS).

1. cPanel → section **Sécurité** → **Statut SSL/TLS** (*SSL/TLS Status*)
2. Cochez la ligne `api.sandaga-online.com`
3. Cliquez sur **Exécuter AutoSSL** (*Run AutoSSL*)
4. ⏳ Attendez 1 à 5 minutes
5. Ensuite : cPanel → **Domaines** → sur la ligne `api.sandaga-online.com`,
   activez **Forcer la redirection HTTPS** (*Force HTTPS Redirect*)

### ✅ Vérification

👉 **https://api.sandaga-online.com/health** (bien en **https**)

- [ ] Le cadenas 🔒 est affiché dans la barre d'adresse, sans avertissement
- [ ] Le JSON `{"status":"ok",...}` s'affiche
- [ ] Taper l'adresse en `http://` redirige automatiquement vers `https://`

### 🔧 Si ça ne marche pas

> **AutoSSL échoue ?** C'est presque toujours le DNS : le domaine doit pointer vers
> O2switch **avant** l'émission du certificat. Revérifiez l'étape 2, attendez, puis
> relancez AutoSSL.
>
> **« Certificat non valide » ?** Videz le cache du navigateur ou testez en navigation privée.

---

# ÉTAPE 11 — Tester une vraie route de l'API

**Objectif :** vérifier que la base de données répond bien à travers l'application.

Dans le terminal de votre PC :

```bash
curl -i https://api.sandaga-online.com/api/v1/products
```

(ou ouvrez simplement l'adresse dans le navigateur)

### ✅ Vérification

- [ ] Je reçois un code `HTTP/1.1 200 OK`
- [ ] Le corps de la réponse contient des produits (les mêmes que sur Render)

Testez aussi une route qui écrit ou qui lit avec authentification, par exemple depuis
Postman : une connexion `POST /api/v1/auth/login` avec un compte existant.

- [ ] La connexion renvoie bien un token

### 🔧 Si ça ne marche pas

> **`500 Internal Server Error` ?** Consultez le log (voir étape 9). C'est presque toujours
> une variable d'environnement manquante.
>
> **Erreur CORS depuis votre frontend ?** Le domaine appelant n'est pas dans `CORS_ORIGINS`.
> Ajoutez-le dans le `.env` du serveur (étape 6), puis **RESTART**.
>
> **`[]` (liste vide) alors que Render a des produits ?** Vous n'êtes pas sur la même base.
> Comparez `DATABASE_URL` sur O2switch et sur Render.

---

# ÉTAPE 12 — Empêcher l'application de s'endormir

**Objectif :** éviter les 10 secondes d'attente pour le premier client de la journée.

On demande au serveur de visiter `/health` toutes les 5 minutes.

1. cPanel → section **Avancé** → **Tâches Cron** (*Cron Jobs*)
2. Dans **Paramètres communs** (*Common Settings*), choisissez
   **Toutes les cinq minutes** (`*/5 * * * *`)
3. Dans **Commande**, collez :

```bash
curl -s https://api.sandaga-online.com/health > /dev/null 2>&1
```

4. Cliquez sur **Ajouter une nouvelle tâche cron** (*Add New Cron Job*)

> 💡 Si O2switch vous envoie un email à chaque exécution, videz le champ
> **Email** en haut de la page des tâches cron.

### ✅ Vérification

- [ ] La tâche apparaît dans la liste des tâches cron
- [ ] Après 10 minutes, `https://api.sandaga-online.com/health` répond **instantanément**

---

# 🎉 Terminé — récapitulatif

Votre API tourne maintenant sur **https://api.sandaga-online.com**, en parallèle de Render,
sur la même base Supabase.

**Ce qu'il reste à faire quand vous serez prêt à basculer :**
dans la configuration de votre frontend, remplacer l'URL de l'API Render par
`https://api.sandaga-online.com/api/v1`. Tant que vous ne le faites pas, rien ne change
pour vos utilisateurs — les deux serveurs cohabitent sans problème.

---

# 📘 Annexe A — Mettre à jour le code plus tard

Quand vous aurez fait des modifications sur votre PC :

**1. Sur votre PC :**
```bash
git add .
git commit -m "description de la modification"
git push origin main
```

**2. Sur le serveur, en SSH :**
```bash
ssh boce8485@houx.o2switch.net
cd ~/buurelec-api
./deploy.sh
```

La toute première fois seulement, rendez le script exécutable :
```bash
chmod +x ~/buurelec-api/deploy.sh
```

Le script [deploy.sh](deploy.sh) enchaîne tout seul : `git pull` → `npm install` →
`prisma generate` → `prisma migrate deploy` → redémarrage. Les deux commandes `prisma` y
reçoivent le chemin du schéma en dur (`--schema=...`), pour ne pas dépendre du dossier courant.

> ⚠️ Si votre utilisateur cPanel ou la version de Node diffèrent, adaptez les variables
> en haut de `deploy.sh` (`APP_NAME`, `NODE_VERSION`).

**Juste redémarrer, sans changement de code :**
```bash
touch ~/buurelec-api/tmp/restart.txt
```
(ou le bouton **RESTART** dans *Setup Node.js App*)

---

# 📘 Annexe B — Fiche de dépannage

### Voir ce que dit l'application

```bash
ssh boce8485@houx.o2switch.net
tail -f ~/buurelec-api/stderr.log
```
`tail -f` reste ouvert et affiche les nouvelles lignes en direct. Rechargez votre API dans
le navigateur pour voir les erreurs apparaître. `Ctrl + C` pour quitter.

### Modifier le `.env` en SSH

```bash
nano ~/buurelec-api/.env
```
- Déplacement : flèches du clavier
- Enregistrer : `Ctrl + O` puis `Entrée`
- Quitter : `Ctrl + X`
- Après toute modification du `.env` → **RESTART obligatoire**

### Vérifier quelles variables l'app voit vraiment

```bash
source /home/boce8485/nodevenv/buurelec-api/22/bin/activate
cd ~/buurelec-api
node -e "require('dotenv').config(); console.log(Object.keys(process.env).filter(k=>/JWT|DATABASE|BREVO|CORS|GEOCODER|EMAIL/.test(k)))"
```
Affiche les **noms** des variables trouvées (pas les valeurs — sans risque).

### Les 5 erreurs les plus fréquentes

| Symptôme | Cause la plus probable | Solution |
|---|---|---|
| 503 / page Passenger | L'app a planté au démarrage | Lire `stderr.log` |
| `Cannot find module` | `npm install` incomplet | Refaire l'étape 7 |
| `Can't reach database` | `DATABASE_URL` erronée | Étape 6, puis RESTART |
| Erreur CORS | Domaine absent de `CORS_ORIGINS` | Étape 6, puis RESTART |
| Modif de code sans effet | Passenger sert l'ancienne version | `touch tmp/restart.txt` |

**Après TOUTE modification du `.env` ou du code : redémarrez.** C'est l'oubli n°1.

---

# 📘 Annexe C — Les règles à ne jamais enfreindre

1. ❌ **Ne jamais** committer le `.env` (dépôt public).
2. ❌ **Ne jamais** lancer `prisma migrate dev`, `prisma db push` ou `prisma:seed`
   sur le serveur — la base est partagée avec la production Render.
3. ❌ **Ne jamais** mettre le code source dans `/home/boce8485/api.sandaga-online.com`.
4. ⚠️ **Une migration Prisma déployée affecte aussi Render.** Déployez la migration une
   seule fois, puis mettez à jour le code des deux côtés.
5. ⚠️ **Ne pas committer `node_modules`** — le client Prisma doit être généré sur le serveur.

---

# 📘 Annexe D — Améliorations recommandées (après le déploiement)

À traiter plus tard, quand tout fonctionne. Rien ici ne bloque la mise en ligne.

- **Limitation de débit désactivée.** Le rate limiting est commenté dans
  [index.js:47-52](index.js#L47-L52). Sur un hébergement mutualisé il n'y a aucun pare-feu
  applicatif devant votre API — à réactiver avant d'y envoyer du trafic réel.
  `trust proxy` est déjà configuré, donc `express-rate-limit` verra les vraies IP clientes.
- **Pas de gestionnaire d'erreurs global ni de route 404.** Une erreur non gérée renvoie
  aujourd'hui la page HTML par défaut d'Express, au lieu d'un JSON propre.
- **`.env` local en désordre.** Les clés en double (`DATABASE_URL`, `EMAIL_FROM`) rendent
  la configuration fragile : c'est la *dernière* ligne qui gagne, ce qui est facile à
  casser par accident.

Dites-moi quand vous voulez qu'on s'attaque à l'un de ces points.


NOTES PERSO: 
Etape 4: 
Clone URL= https://github.com/Dimkha516/Buurelec-E-com-Back-O2switch.git
Repository Path= /home/boce8485/repositories/Buurelec-E-com-Back-O2switch
Repositoty Name= Buurelec-E-com-Back-O2switch