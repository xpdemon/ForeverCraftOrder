# Forever Craft Order

Commandes de craft entre joueurs pour WoW Forever (client 16001), sur le modèle des commandes de retail :
un client publie une commande (objet, quantité, compos fournies ou non, pourboire), les artisans qui ont
l'addon la voient dans une liste et peuvent l'accepter, ce qui met les deux joueurs en relation.
Interface en français ou en anglais.

## Comment ça marche (et pourquoi comme ça)

Sur les royaumes live de Forever, un addon **ne peut ni écrire dans le chat ni envoyer de messages cachés
dans un canal** (`C_ChatInfo.AreOutgoingAddonChatMessagesRestricted`). Un message refusé peut faire exclure
le compte du canal. Seuls les **chuchotements d'addon** (invisibles, d'un joueur à un autre) passent.
L'addon n'utilise donc **aucun canal** : tout passe par ces chuchotements, entre les utilisateurs de
l'addon qui se connaissent.

| Étape | Comment |
|---|---|
| Se trouver | L'addon pose une question invisible aux joueurs autour de toi : ta guilde, tes amis, ton groupe et (option, active par défaut) les joueurs que tu cibles, survoles ou vois parler dans le chat. Ceux qui ont l'addon répondent et deviennent des contacts ; les autres ne voient rien. Chaque joueur n'est interrogé qu'une fois par semaine. `/fco ajouter Prénom Nom` le fait pour un joueur précis. |
| Publier | La commande est ouverte tout de suite et part, par chuchotement d'addon, à tous tes contacts en ligne. En ville, l'addon met aussi une ligne lisible dans ta barre de chat pour Commerce (option), pour les joueurs sans l'addon : **tu appuies sur Entrée**. Elle finit par une étiquette que l'addon lit : `<FCO:id:qté:compos:pourboire>`, identique en FR et en EN. |
| Voir | Les commandes reçues de tes contacts, et les lignes vues dans **tous** les canaux que ton personnage a rejoints (Commerce...) et la guilde, sont rangées dans la liste. |
| Accepter | Chuchotement d'addon au client. **Son** addon répond oui ou non : premier arrivé, premier servi. Une commande prise ou annulée disparaît aussitôt chez ses contacts en ligne. |
| Se contacter | Boutons Chuchoter / Inviter. L'échange (objets, compos, pourboire) se fait à la main : échange direct ou courrier. |
| Rattraper | À la connexion, l'addon demande à 8 contacts les commandes, offres et artisans qu'ils connaissent, et salue les autres : ceux qui sont en ligne reçoivent alors tes commandes ouvertes, et toi les leurs. Chaque contact présente ceux qu'il connaît : il suffit d'en trouver un pour rejoindre tout le réseau. |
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

**Transmutations** : ce qui ne se fait que par transmutation (Barre d'arcanite, essences élémentaires,
Feu élémentaire) se commande comme l'achat du CD de l'alchimiste. La commande s'affiche
« Transmutation : [Barre d'arcanite] », la ligne du chat dit « transmutation », et les compos sont
fournies par défaut : le client les apporte, le pourboire paie le CD.
- L'Essence d'eau (de la terre ou du non-mort) et l'Essence de terre (du feu ou de la vie) : le client
  clique sur l'essence qu'il apporte. La ligne la nomme, et un clic de l'alchimiste sur le travail ouvre la
  bonne recette.
- L'alchimiste voit son CD sur la commande : « CD prêt » ou « CD dans 14 h ».
- Barre d'or et Barre de vrai-argent se fondent aussi au minage : elles restent des commandes ordinaires.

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
publie comme une commande (envoyée aux contacts en ligne, et dans Commerce avec Entrée), avec son propre
code `<FCO+...>`.
- Seules les recettes connues de ce personnage peuvent être proposées (lues dans sa fenêtre de métier).
- Le temps de recharge (transmutations...) est lu dans la fenêtre de métier et part avec l'offre :
  l'acheteur voit « dispo maintenant » ou « dispo dans 14 h ».
- Une même offre ne peut être republiée que toutes les 10 minutes (pas de spam), et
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
Trois étapes : la langue et le rôle, puis la publication (annoncer aussi dans Commerce ou non) et la
recherche des autres utilisateurs (parmi les joueurs croisés ou non, ajout d'un joueur par son nom), puis
quoi faire ensuite selon le rôle. Chaque choix s'applique tout de suite ; fermer garde les
choix faits.

**Mises à jour** : chaque message de l'addon porte sa version. Si un autre joueur a une version plus
récente, l'addon le dit une fois par session (et aux connexions suivantes jusqu'à la mise à jour).

## L'ancien canal de l'addon

Jusqu'à la version 0.13, l'addon rejoignait un canal personnalisé, `ForeverCraftOrders`. Le premier
joueur présent dans un canal personnalisé en est le propriétaire : il peut y rendre muets ou bannir les
autres, et aucun addon ne peut l'en empêcher. L'addon ne rejoint donc plus aucun canal.
- Si ton personnage y est encore (le jeu le rejoint tout seul à la connexion), les lignes qui y passent
  restent lues, et ses membres sont interrogés par la synchro : les joueurs des anciennes versions y sont.
- Les options proposent de le quitter (bouton « Quitter l'ancien canal »), et `/fco contacts` le signale.
- Les anciennes versions (0.12 et 0.13) reçoivent les commandes envoyées directement et répondent aux
  questions de l'addon : elles restent dans le réseau.

## Options

Échap > Options > AddOns > **Forever Craft Order**, ou bouton **Options** de la fenêtre, ou `/fco options`.

- **Langue** : Français / English (par défaut, la langue du jeu)
- **Rôle de ce personnage** : Artisan / Acheteur / Les deux ; bouton **Assistant de configuration**
- **Publication** : annoncer aussi dans Commerce (en ville), pour les joueurs sans l'addon. La case
  « Aussi dans Commerce » du formulaire change aussi ce choix. Les utilisateurs de l'addon en ligne
  reçoivent la commande dans tous les cas.
- **Utilisateurs de l'addon** : les chercher aussi parmi les joueurs croisés (cible, survol, chat) ;
  ajouter un joueur par son nom ; nombre de contacts connus et en ligne ; quitter l'ancien canal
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
- `/fco contacts` : les utilisateurs de l'addon connus, ceux en ligne, la recherche en cours
- `/fco ajouter Prénom Nom` (ou `/fco add`) : demande à ce joueur s'il a l'addon, et l'ajoute à tes contacts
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

1. **Les deux** : `/fco ajouter Prénom Nom` avec le nom de l'autre (ou le cibler) → « X utilise l'addon ».
2. **Artisan** : ouvrir sa fenêtre de métier une fois → message « N recettes connues enregistrées ».
3. **Client** : `/fco nouvelle`, cliquer dans « Objet », shift-clic sur un objet que l'artisan sait faire
   (ou taper son ID), régler compos et pourboire, **Publier** → « envoyée à 1 utilisateur de l'addon en
   ligne ». En ville, **Entrée** dans le chat l'annonce aussi dans Commerce.
4. **Artisan** : la commande apparaît dans « Commandes » avec « Tu sais le faire » + un son. **Accepter**.
   → l'artisan la voit dans « Mes travaux », le client reçoit une alerte « X accepte ta commande ».
5. Tester **Chuchoter**, **Inviter**, puis **Terminée** côté client → l'artisan est prévenu, la ligne disparaît.
   Ou, côté artisan : clic sur la commande dans « Mes travaux » (fenêtre de métier ouverte sur la recette),
   puis **Honorée** → le client est prévenu, la commande se ferme des deux côtés.
6. Refaire la publication hors ville, sans « Aussi dans Commerce », puis en anglais (options).
7. Variantes : Abandonner (artisan), Annuler (client), un 3e joueur qui accepte une commande déjà prise,
   `/reload` puis `/fco sync`, le client se déconnecte pendant que l'artisan regarde la liste.

À noter pendant le test (`/fco debug` aide) :
- la ligne part-elle bien avec l'Entrée, dans Commerce ? Un message rouge du serveur ?
- cibler un joueur qui a l'addon en fait-il un contact (`/fco contacts`) ?
- les chuchotements d'addon passent-ils entre les deux comptes (et entre factions, si possible) ?
- l'onglet « Mes travaux » et les alertes arrivent-ils côté client et côté artisan ?
- la fenêtre de métier remplit-elle bien les recettes (sinon : quel métier, quel message) ?
- le panneau d'options apparaît-il dans Échap > Options > AddOns ?

## Limites connues du prototype

- Aucune garantie sur l'échange : rien n'empêche un joueur de ne pas payer ou de garder les compos.
  Le courrier en contre-remboursement limite le risque.
- Une commande ne part en direct qu'aux contacts **connectés** que son auteur connaît ; les autres la
  reçoivent par la synchro, ou quand ils croisent son auteur ou un contact qui l'a vue. À la connexion,
  l'addon demande les commandes en cours à 8 contacts (il passe au suivant si l'un est absent ou ne
  répond pas). Chacun renvoie **toutes** les commandes qu'il connaît, une dizaine par message dans un
  format compact, et lui présente quelques autres utilisateurs.
- Un tout nouveau joueur, sans guilde ni amis qui ont l'addon, ne voit rien tant qu'il n'a croisé aucun
  utilisateur (cible, survol, chat en ville) : il suffit d'en trouver un. `/fco ajouter` aide à démarrer.
- Les chuchotements d'addon ne passent pas d'une faction à l'autre : chaque faction a son propre réseau.
- Une diffusion à beaucoup de contacts prend du temps (le jeu limite un addon à environ un message par
  seconde) ; les réponses (acceptation, confirmation) passent toujours avant.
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
langue anglaise, réseau sans canal (joueurs ciblés, guilde, amis, chat, autre faction, option désactivée,
envoi direct, commande prise ou annulée retirée chez les contacts, salut à la connexion, `/fco ajouter`,
`/fco contacts`), ancien canal (lu, plus rejoint, quitter, réglages de 0.13), absence de Commerce, noms Forever (nom de famille, pas de royaume),
mode test, fenêtre de métier classique et catégories repliées, enchantements, annonce de version,
catalogue (recherche, choix d'un objet ou d'un enchantement), partage des artisans connus,
bouton de la minimap, traductions complètes, et la construction
de l'interface et des options (avec de faux cadres : la mise en page réelle n'est vérifiable qu'en jeu).
Elle tourne aussi sur GitHub à chaque push.
