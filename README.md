# Forever Craft Order

Commandes de craft entre joueurs pour WoW Forever (client 16001), sur le modèle des commandes de retail :
un client publie une commande (objet, quantité, compos fournies ou non, pourboire), les artisans qui ont
l'addon la voient dans une liste et peuvent l'accepter, ce qui met les deux joueurs en relation.
Interface en français ou en anglais.

## Comment ça marche (et pourquoi comme ça)

Sur les royaumes live de Forever, un addon **ne peut ni écrire dans le chat ni envoyer de messages cachés
dans un canal** (`C_ChatInfo.AreOutgoingAddonChatMessagesRestricted`). Un message refusé peut faire exclure
le compte du canal. Seuls les **chuchotements d'addon** (invisibles, d'un joueur à un autre) passent. D'où :

| Étape | Comment |
|---|---|
| Publier | L'addon met une ligne lisible dans ta barre de chat, dans le canal choisi dans les options (Commerce ou canal de l'addon) ; **tu appuies sur Entrée**. Elle finit par une étiquette que l'addon lit : `<FCO:id:qté:compos:pourboire>`, identique en FR et en EN. |
| Voir | Chaque addon lit ces lignes dans **tous** les canaux que son joueur a rejoints (et la guilde) et les range dans la liste. |
| Accepter | Chuchotement d'addon au client. **Son** addon répond oui ou non : premier arrivé, premier servi. |
| Se contacter | Boutons Chuchoter / Inviter. L'échange (objets, compos, pourboire) se fait à la main : échange direct ou courrier. |
| Rattraper | À la connexion, l'addon demande aux 5 derniers utilisateurs croisés les commandes qu'ils connaissent. |
| Tenir à jour | Tant que la liste est affichée, l'addon demande en silence aux propriétaires si leurs commandes tiennent toujours (10 questions/min au plus). Les commandes prises, annulées, ou dont le propriétaire est déconnecté disparaissent. |

Une commande non republiée disparaît des listes après 60 min par défaut (bouton **Republier**).

**Catalogue** (bouton « Catalogue... » du formulaire, ou `/fco catalogue`) : toutes les recettes du jeu
par métier (Forge, Couture, Travail du cuir, Ingénierie, Alchimie, Enchantement, Cuisine, Secourisme,
fonte du Minage), avec une recherche par nom. Un clic met l'objet ou l'enchantement dans le formulaire :
pas besoin de l'avoir sur soi ni d'en voir un lien. Les noms et icônes viennent du jeu, dans sa langue
(ceux des objets arrivent du serveur au fil de l'affichage). Le filtre **Utilisable par moi** ne garde
que ce que ton personnage peut porter (armures et armes de sa classe, mailles ou plaques à partir du
niveau 40 pour les classes qui les reçoivent alors) et utiliser à son niveau.

**Message de publication** (options) : le texte de l'annonce est personnalisable, par exemple
`WTB craft {objet}{qte} - {compos} - tip {pourboire}`. Seul `{objet}` est obligatoire (c'est le lien que
l'addon lit) ; le code `<FCO:...>` est toujours ajouté à la fin. Noms anglais acceptés (`{item}`, `{qty}`,
`{mats}`, `{tip}`). Un message sans `{objet}`, ou trop long pour le chat, est remplacé par celui par défaut.

**Composants** : le formulaire montre les composants de la recette choisie (tirés du catalogue). Un clic
sur chacun dit si tu le fournis ou si l'artisan l'apporte ; « Sans compos » et « Compos fournies »
décochent ou cochent tout. L'artisan voit « compos fournies : 1 sur 3 » et, au survol de la commande, la
liste des composants avec les quantités et qui apporte quoi. Un objet qui se fait de plusieurs façons (Barre d'or : fonte
du minerai ou transmutation du fer) n'a pas de liste : la commande nomme l'objet, pas la recette, donc on
garde les trois choix.

**Mes travaux** : un clic sur une commande ouvre ta fenêtre de métier sur sa recette, avec la quantité
à faire (si la fenêtre est fermée, le clic la lance ; en combat, l'addon ne peut pas). Une fois l'échange
fait, **Honorée** prévient le client : sa commande se ferme chez lui comme chez toi. S'il n'est pas
connecté, la commande reste dans tes travaux.

**Enchantements** : une commande peut demander un enchantement au lieu d'un objet (catalogue, shift-clic
sur un lien d'enchantement, ou `enchant:ID`). L'artisan voit « Tu sais le faire » s'il le connaît.

**Artisans connus** : quand un joueur demande une synchro, l'addon de l'artisan lui envoie la liste des
recettes que ce personnage connaît (lue dans sa fenêtre de métier). Le catalogue affiche alors, pour
chaque recette, les artisans connus qui savent la faire (et tes autres personnages), oubliés après deux
semaines sans nouvelles. Ces envois passent après tous les autres messages : ils ne retardent jamais
une acceptation.

**Offres de services** : l'inverse d'une commande. Un artisan propose une recette qu'il connaît (bouton
« Proposer » du catalogue, ou « Je propose mes services » dans l'onglet « Mes annonces », dont le bouton
« Catalogue... » ne montre alors que tes recettes, filtre « Mes recettes ») avec un prix et
qui apporte les compos, par exemple une transmutation d'arcanite à 5 po, compos à apporter. Elle se
publie comme une commande (Entrée dans le chat), avec son propre code `<FCO+...>`.
- Seules les recettes connues de ce personnage peuvent être proposées (lues dans sa fenêtre de métier).
- Le temps de recharge (transmutations...) est lu dans la fenêtre de métier et part avec l'offre :
  l'acheteur voit « dispo maintenant » ou « dispo dans 14 h ».
- Une même offre ne peut être republiée que toutes les 10 minutes (pas de spam dans le canal), et
  5 offres au maximum par personnage.
- L'onglet « Offres » liste celles des autres, avec un filtre « dispo maintenant » et les boutons
  **Réserver** et Chuchoter.
- **Réserver** envoie la demande à l'artisan en message d'addon privé (rien dans le chat). S'il est
  connecté et que l'offre est libre, son addon confirme tout seul : l'offre devient une commande prise
  par lui, dans « Mes annonces » côté acheteur et « Mes travaux » côté artisan, avec le circuit habituel
  (Terminée, Annuler, Abandonner). Une offre n'est réservée que par un acheteur à la fois : les autres
  reçoivent « déjà réservée », et elle redevient libre quand le travail se termine. Sans réponse en
  15 s (hors ligne, pas l'addon), la réservation est abandonnée. Tant que l'onglet est ouvert, l'addon
  vérifie auprès des artisans que leurs offres tiennent toujours (retirées ou réservées : masquées). Si l'addon a la liste de recettes de l'artisan, l'offre est marquée « recette vérifiée » ;
  si cette liste ne contient pas la recette, l'offre est masquée et une liste à jour est demandée à
  l'artisan (il vient peut-être de l'apprendre).
- Les offres passent aussi par la synchro. Les versions jusqu'à 0.6 les ignorent.

**Artisans** (onglet) : les utilisateurs de l'addon, leurs métiers et leurs niveaux (« Forge 285/300 ·
Minage 300/300 »), avec **Chuchoter**, **Inviter** et **Recettes**.
- **Recettes** ouvre le catalogue sur ce que ce joueur sait faire, métier par métier (son meilleur métier
  d'abord, ou celui recherché). Un clic sur la puce « Recettes de … » rend tout le catalogue.
- Un joueur connu seulement par relais n'a pas encore envoyé sa liste : le bouton devient **Demander** et
  la lui réclame directement. Le catalogue s'ouvre dès qu'elle arrive. Hors ligne, le bouton attend son
  retour ; sans réponse, il propose de réessayer.
- Les niveaux sont lus dans la liste des compétences du personnage à la connexion, et dans la fenêtre de
  métier quand elle s'ouvre. Ils voyagent avec la synchro, par identifiant de métier (un client anglais
  et un client français voient chacun les noms dans leur langue). Chaque joueur transmet aussi ceux des
  autres qu'il connaît (moins de 7 jours) : la liste se remplit vite, et ce qui est relayé est marqué.
- Recherche par nom ou par début de métier (« forge », « tailor ») : la liste se trie alors par niveau
  dans ce métier. Filtre « En ligne seulement ».
- En ligne ou non : à l'affichage, l'addon demande aux premiers de la liste (12 au plus, pas plus d'une
  fois toutes les 2 minutes) par un message d'addon privé. Le serveur répond « joueur introuvable » pour
  un absent (message masqué).
- Limites : seuls les joueurs dont l'addon a eu des nouvelles (14 jours) apparaissent, et un niveau
  peut dater de la dernière synchro avec ce joueur.

**Rôle du personnage** : Artisan, Acheteur ou Les deux (par défaut), choisi dans l'assistant ou les
options.
- **Acheteur** : pas d'onglets Commandes ni Mes travaux (sauf s'il reste des travaux), le formulaire ne
  passe que des commandes, pas d'alerte « commande que tu peux réaliser ». Il n'apparaît pas dans la
  liste des artisans et n'envoie pas sa liste de recettes.
- **Artisan** : pas d'onglet Offres, le formulaire ne propose que des offres.

**Assistant de configuration** : il s'ouvre tout seul la première fois qu'un personnage se connecte avec
l'addon (`/fco assistant`, ou bouton « Assistant de configuration » des options, pour le relancer).
Trois étapes : la langue et le rôle, puis où publier (Commerce ou canal de l'addon, qu'on peut rejoindre
de là), puis quoi faire ensuite selon le rôle. Chaque choix s'applique tout de suite ; fermer garde les
choix faits.

**Mises à jour** : chaque message de l'addon porte sa version. Si un autre joueur a une version plus
récente, l'addon le dit une fois par session (et aux connexions suivantes jusqu'à la mise à jour).

## Le canal de l'addon

Un canal de discussion personnalisé, `ForeverCraftOrders` par défaut (modifiable dans les options).

- **Rejoindre** : le jeu ne laisse un addon rejoindre un canal que sur un clic du joueur. L'addon le rejoint
  donc à ton premier clic dans l'addon (ou `/fco`), si l'option « Rejoindre automatiquement » est cochée,
  ou avec le bouton **Rejoindre** des options. Le jeu le rejoint ensuite tout seul à chaque connexion.
- **Quitter** (options) : quitte le canal, coupe la connexion automatique et remet la publication sur Commerce.
- **Refus** : si le canal est protégé par un mot de passe ou que le serveur te refuse (banni, muet...),
  l'addon le dit, n'essaie plus pendant la session et ne tape jamais de mot de passe : change de nom de canal.
- Le canal est un canal de discussion normal : les lignes de commande y sont visibles, et n'importe quel
  joueur peut le rejoindre avec `/join ForeverCraftOrders`.

## Options

Échap > Options > AddOns > **Forever Craft Order**, ou bouton **Options** de la fenêtre, ou `/fco options`.

- **Langue** : Français / English (par défaut, la langue du jeu)
- **Rôle de ce personnage** : Artisan / Acheteur / Les deux ; bouton **Assistant de configuration**
- **Publier les commandes dans** :
  - le canal **Commerce** : toute la ville, y compris les joueurs sans l'addon (uniquement en ville) ;
  - **uniquement le canal de l'addon** : les utilisateurs de l'addon, où qu'ils soient.
  Le bouton « Publier dans » du formulaire change aussi ce choix.
- **Canal de l'addon** : nom, Changer, Rejoindre / Quitter, état (n° du canal), connexion automatique
- Masquer les commandes des autres dans le chat (elles restent dans la liste)
- Sons et alertes
- Bouton sur la minimap (clic gauche : fenêtre, clic droit : options, glisser : déplacer)
- Durée de visibilité d'une commande non republiée : 30 / 60 / 120 / 240 min

## Installation

Déjà fait sur ce PC : `F:\World of Warcraft\_forever_\Interface\AddOns\ForeverCraftOrder` est un lien
(jonction) vers `E:\projets\ForeverCraftOrder\ForeverCraftOrder`. Toute modification du projet est prise
en compte au prochain `/reload` (un **nouveau fichier** demande de revenir à l'écran des personnages).

Ailleurs : installer depuis CurseForge, ou copier le dossier `ForeverCraftOrder/` (celui qui contient
le `.toc`) dans `Interface\AddOns\`. Depuis les sources, la version affichée est « dev » : le numéro
n'existe que dans le tag git et le packager l'écrit dans le `.toc` publié.

## Commandes

- `/fco` (ou `/commandes`) : ouvre la fenêtre — aussi avec le bouton de la minimap et le menu des addons
- `/fco nouvelle` (ou `/fco new`) : ouvre directement l'onglet de commande
- `/fco options` : réglages
- `/fco assistant` (ou `/fco setup`) : relance l'assistant de configuration
- `/fco sync` : redemande les commandes connues aux autres utilisateurs
- `/fco minimap` : affiche ou cache le bouton de la minimap
- `/fco test` / `/fco test stop` : mode test avec un seul compte (voir plus bas)
- `/fco debug` : affiche les messages échangés

## Tester en jeu

### Avec un seul compte : `/fco test`

Deux commandes fictives de « Testeur Fictif » arrivent dans l'onglet Commandes : la 1re est confirmée
quand tu l'acceptes, la 2e refusée (déjà prise). Tes commandes ouvertes sont prises par un artisan fictif
après quelques secondes. Les messages vers le joueur fictif ne partent pas ; `/fco test stop` retire tout. Le test vérifie aussi qu'un
chuchotement d'addon envoyé à soi-même revient bien (message dans le chat).

### Avec deux comptes

Il faut **deux personnages sur deux comptes** (ou un ami), les deux avec l'addon, dans la même ville.

1. **Les deux** : `/fco` → message « Canal ForeverCraftOrders rejoint (n° X) ».
2. **Artisan** : ouvrir sa fenêtre de métier une fois → message « N recettes connues enregistrées ».
3. **Client** : `/fco nouvelle`, cliquer dans « Objet », shift-clic sur un objet que l'artisan sait faire
   (ou taper son ID), régler compos et pourboire, **Publier**, puis **Entrée** dans le chat.
   → l'onglet « Mes commandes » passe de « Pas encore publiée » à « Ouverte ».
4. **Artisan** : la commande apparaît dans « Commandes » avec « Tu sais le faire » + un son. **Accepter**.
   → l'artisan la voit dans « Mes travaux », le client reçoit une alerte « X accepte ta commande ».
5. Tester **Chuchoter**, **Inviter**, puis **Terminée** côté client → l'artisan est prévenu, la ligne disparaît.
   Ou, côté artisan : clic sur la commande dans « Mes travaux » (fenêtre de métier ouverte sur la recette),
   puis **Honorée** → le client est prévenu, la commande se ferme des deux côtés.
6. Refaire la publication avec « Publier dans : canal ForeverCraftOrders », puis en anglais (options).
7. Variantes : Abandonner (artisan), Annuler (client), un 3e joueur qui accepte une commande déjà prise,
   `/reload` puis `/fco sync`, le client se déconnecte pendant que l'artisan regarde la liste.

À noter pendant le test (`/fco debug` aide) :
- la ligne part-elle bien avec l'Entrée, dans Commerce et dans le canal de l'addon ? Un message rouge du serveur ?
- le canal de l'addon est-il rejoint au premier clic ? Est-il partagé entre Alliance et Horde ?
- les chuchotements d'addon passent-ils entre les deux comptes (et entre factions, si possible) ?
- l'onglet « Mes travaux » et les alertes arrivent-ils côté client et côté artisan ?
- la fenêtre de métier remplit-elle bien les recettes (sinon : quel métier, quel message) ?
- le panneau d'options apparaît-il dans Échap > Options > AddOns ?

## Limites connues du prototype

- Aucune garantie sur l'échange : rien n'empêche un joueur de ne pas payer ou de garder les compos.
  Le courrier en contre-remboursement limite le risque.
- Seuls les joueurs **connectés et dans le même canal** voient une publication en direct ; la synchro
  et la republication compensent en partie. À la connexion, l'addon demande les commandes en cours à
  8 utilisateurs de l'addon connectés (il passe au suivant si l'un est absent ou ne répond pas). Chacun
  renvoie **toutes** les commandes qu'il connaît, une dizaine par message dans un format compact, et lui
  présente quelques autres utilisateurs. S'il en connaît moins de 8, l'addon complète avec les membres
  du canal de l'addon (lus dans la liste des canaux du jeu) : un tout nouveau joueur trouve ainsi les
  autres utilisateurs dès qu'il est dans le canal. Un membre sans l'addon ne voit rien (message d'addon
  invisible). Seules les commandes qu'au moins un utilisateur connecté a vues passer sont récupérables :
  le jeu ne donne pas accès aux messages arrivés avant la connexion.
- Canal de l'addon : le premier joueur qui le crée en est le propriétaire et pourrait y mettre un mot de
  passe ou bannir des joueurs (l'addon le détecte ; il faut alors changer de nom). D'après les notes de
  l'addon LayerSwap, le jeu a déjà bloqué des comptes sur un canal personnalisé où passaient des messages
  cachés d'addon ; ici seules des lignes tapées par les joueurs y passent, mais c'est à surveiller.
- Les compos sont un simple mode (aucune / toutes / en partie), pas une liste détaillée.
- Les catégories repliées de la fenêtre de métier sont lues (l'addon les ouvre le temps de la lecture
  puis les referme), mais pas les recettes masquées par un filtre de la fenêtre (recherche, « composants
  disponibles ») : retire le filtre une fois pour qu'elles soient enregistrées.

## Publier une version

Tout est automatique (même outil que XpAura : BigWigs packager, via GitHub Actions) :

```powershell
.\release.ps1 0.3.0
```

Le script vérifie que tout est commité et que la simulation passe, pousse `main` puis le tag `0.3.0`.
GitHub Actions relance les tests, construit le zip (dossier `ForeverCraftOrder/` seul, sans les tests),
écrit la version dans le `.toc`, génère le changelog à partir des commits, crée la release GitHub et
envoie le fichier sur CurseForge pour le jeu Forever. Un tag `0.3.0-beta1` publie une bêta.

Mis en place une fois pour toutes :
- le projet CurseForge, son ID dans le `.toc` (`## X-Curse-Project-ID`) ;
- le secret `CF_API_TOKEN` du dépôt GitHub (jeton créé sur CurseForge > My API Tokens).

## Régénérer le catalogue

`ForeverCraftOrder/Catalog.lua` est généré à partir des tables du client Forever, exportées en CSV depuis
wago.tools (onglet DB2, build Forever) : `SkillLineAbility`, `SpellEffect`, `SpellReagents`, `SkillLine`
(EN et FR). Les mettre dans `data/raw/` (`SkillLine.enUS.csv`, `SkillLine.frFR.csv`, `SkillLineAbility.csv`,
`SpellEffect.csv`, `SpellReagents.csv` ; dossier hors git), puis :

```powershell
python tools\gen_catalog.py 1.60.1.71139
```

À refaire quand une mise à jour du jeu ajoute des recettes.

## Tests hors jeu

Simulation de plusieurs clients (réseau, canaux et chat simulés, Lua 5.1) :

```powershell
& "C:\Program Files (x86)\Lua\5.1\lua.exe" tests\sim.lua
```

Elle couvre la lecture des lignes, publication/acceptation/premier arrivé, abandon, fin, usurpation,
synchro, propriétaire hors ligne ou sans addon, limite de débit, vérification des listes, expiration,
langue anglaise, canal de l'addon (connexion au clic, publication réservée à ses membres, quitter,
renommer, refus, mot de passe), absence de Commerce, noms Forever (nom de famille, pas de royaume),
mode test, fenêtre de métier classique et catégories repliées, enchantements, annonce de version,
catalogue (recherche, choix d'un objet ou d'un enchantement), partage des artisans connus,
bouton de la minimap, traductions complètes, et la construction
de l'interface et des options (avec de faux cadres : la mise en page réelle n'est vérifiable qu'en jeu).
Elle tourne aussi sur GitHub à chaque push.
