# Validation de la finalisation professionnelle — 28 novembre 2026

## Mise à jour V1.3 — vérification avant service et brouillons hors file

- `npm run check` : **209 contrôles réussis**, soit 82 tests unitaires (dont neuf nouveaux contrôles de reprise/archivage) et 127 contrôles PostgreSQL, puis compilation TypeScript et build réussis. La chaîne GitHub réexécute ces vérifications avant déploiement.
- **Quatre nouveaux parcours Chromium/WebKit réussis** : deux copies locales sans opération serveur, dont une table inexistante et un service futur non visité, reprises avec choix explicite ; copie divergente d’un ticket déjà payé, archivée localement sans changer les commandes, lignes ou paiements serveur. Retour à « Connecté » et absence de réapparition après rechargement vérifiés. La chaîne GitHub exécute aussi l’intégralité des parcours antérieurs avant publication.
- Régression PostgreSQL isolée reproduisant exactement `caisse_orders_table_id_fkey` : tentative entièrement annulée, aucun article ni reçu d’opération partiel. Création avec une table valide puis 49 € CB et 300 € espèces sur un ticket fictif de 349 €, double envoi du premier paiement sans duplication et solde exact vérifiés.
- Les tests interdisent une reprise sur ticket payé, service clôturé, table d’un autre service ou déjà occupée, produit absent et copie modifiée entre consultation et action. Un paiement inconnu réellement présent dans IndexedDB bloque l’archivage malgré un affichage ancien de la file. Une panne du stockage d’archive laisse le brouillon actif intact. Le marqueur d’archivage empêche la réimportation depuis un ancien livre de brouillons.
- Vérification réelle en lecture seule : Supabase `ACTIVE_HEALTHY`, Realtime `SUBSCRIBED`, 20 articles actifs ; aucune commande, ligne ou paiement orphelin, aucun ticket réglé déséquilibré ni surpaiement. Les **33 anciens paiements** ont été comparés champ par champ à la copie privée et sont inchangés. Les nouveaux règlements du restaurant ne sont pas assimilés à des essais.
- Copie complète préalable `3aa9ce16-6116-4eb1-8c2b-ac263294ba2c` chiffrée et confirmée dans l’artefact `15265544742` de l’exécution `46146302168`. Aucune migration de schéma ni écriture financière en production pour cette correction.

Le navigateur utilisateur reste inaccessible à l’outil. La liste et les destinations des copies locales doivent donc être vérifiées sur l’appareil par l’utilisateur avant de conclure que toutes ses saisies sont confirmées. Aucun bouton n’efface automatiquement les deux copies signalées sur cet appareil.

## Mise à jour V1.2 — synchronisation, tickets réglés et couleurs de salle

- `npm run check` : **200 contrôles réussis** (73 tests unitaires et les 127 contrôles PostgreSQL existants), compilation TypeScript et build de production réussis.
- Chromium et WebKit isolés : **29 parcours réussis**, un scénario SIGKILL ignoré sur WebKit et exécuté réellement sur Chromium. Les huit dimensions et les parcours historiques sont conservés ; captures Mac, iPad et iPhone relues.
- Nouveaux parcours sur les deux moteurs : renommage pendant une confirmation retardée sans perdre la saisie ; refus concurrent repris explicitement depuis la fenêtre ; nom de table présent avant la première sauvegarde ; suppression depuis le menu principal exigeant « supprimer » avec ticket, articles et paiements strictement conservés ; règlement possible après une révision de titre/statut, mais révision obligatoire après un vrai changement financier ; ticket payé automatiquement présent dans « Déjà réglées » avec son total TTC et ses articles consultables sans bouton de nouveau paiement.
- Couleurs réellement contrôlées dans le navigateur : orange translucide pour occupée/à encaisser, rouge translucide pour réglée. Le rouge persiste au rechargement ; « Disponible » revient au vert au prochain rechargement aussi, sans changer commandes ou règlements. La réutilisation crée un nouveau ticket indépendant.
- Aucune migration SQL pour cette mise à jour. Schéma 3 et abonnement Realtime réel `SUBSCRIBED` vérifiés en lecture seule ; les 20 articles existants sont présents. Aucun paiement fictif créé en production.
- Copie complète préalable `7bc2f197-710f-414d-a259-68e63d42e35b` chiffrée et confirmée dans l’artefact GitHub `15264823184`, exécution `46146302168` tentative 2. La restauration du même schéma depuis la copie précédente a déjà été vérifiée, avec 21 tables restaurées et répétition d’un ancien paiement sans doublon.

Les limites concernant les appareils physiques et l’absence de certification ci-dessous restent applicables. Ces essais locaux n’affirment pas qu’une opération encore inconnue sur un autre appareil est confirmée : la reprise conserve sa clé et attend l’accusé du serveur.

## Version professionnelle précédente

Cette section remplace les limites de navigateur et de sauvegarde décrites dans les comptes rendus historiques ci-dessous.

- `npm run check` : **195 contrôles réussis** (68 tests unitaires, 20 contrats PostgreSQL, 14 passerelle, 14 corrections articles, 13 salle/restauration, 15 classement/retrait, 21 services, 12 opérations professionnelles, 9 reprises sauvegardes, 1 migration d’un ancien bilan clôturé, 8 états manuels de table), puis compilation TypeScript et build réussis.
- Chromium et WebKit isolés : **17 parcours réussis**, un scénario SIGKILL volontairement limité à Chromium (donc ignoré sur WebKit). Les huit parcours fonctionnels sont exécutés sur les deux moteurs. Dimensions 320×568, 390×844, 768×1024, 820×1180, 1024×768, 1180×820, 1440×900 et 844×390 ; aucun débordement horizontal, total et action visibles, 18 lignes accessibles en plein écran. Captures relues.
- Vérifications : changement immédiat de table, brouillons indépendants, actualisation, ouverture hors connexion via service worker, reconnexion, vraie interruption SIGKILL du seul processus de test et reprise du profil, deux contextes simultanés, conflit avec copie conservée, paiement partiel/mixte, réponse perdue et snapshot retardé, absence de doublon, transfert/fusion, correction avec paiement original strictement intact, réutilisation, service futur/reprise/clôture, exports CSV/Excel comparés au centime avec les reçus de PostgreSQL.
- PDF réel généré en trois pages avec intitulés longs : rendu Poppler et contrôle visuel après correction des sauts de page. Fond/comptage/écart de caisse et clôtures protégées vérifiés en SQL.
- Sauvegarde réelle préalable déchiffrée et restaurée dans PostgreSQL embarqué sur le schéma étendu : les 19 tables et chaque ancien champ sont identiques ; ancien paiement rejoué sans duplication. Un ancien bilan schema2 clôturé conserve exactement son rapport et son empreinte après migration.
- Chiffrement natif PostgreSQL RSA/AES-256 vérifié par déchiffrement local. Worker OIDC : signatures, audience, identité du dépôt/workflow/branche et absence d’appels non autorisés vérifiées. TypeScript de l’Edge Function contrôlé.
- Audit npm local : aucune vulnérabilité signalée. Analyse du paquet publié : aucun secret Supabase ou clé privée de sauvegarde.
- Comparaison avant migration avec la copie privée réelle : 19 tables intactes, dont les 33 règlements, 24 commandes, 79 lignes et 29 réservations. Aucun paiement fictif créé en production.

**Limites explicites** : aucun essai sur les appareils physiques ni capture du vrai Safari (outil indisponible). WebKit est un moteur de test, pas une garantie pour chaque version iOS. Aucune restauration destructive du projet Supabase de production. Les tests isolés ne constituent pas une certification fiscale. L’abonnement Realtime de production a été confirmé SUBSCRIBED en lecture seule et la copie externe réelle a été téléchargée, déchiffrée et restaurée (voir addendum).

## Historique des versions précédentes

# Vérifications du 16 novembre 2026

## Automatique

`npm run check` : 12 tests applicatifs et 20 vérifications PostgreSQL réussis, puis compilation TypeScript et build Vite.

- Centimes, arrondis HT/TVA/TTC, dates de Paris et changements d’heure.
- Répartition de paiements partiels et mixtes, y compris des règlements d’un centime ; sommes réconciliées sans montant négatif.
- Stockage IndexedDB durable, idempotence de la clé locale et isolation entre utilisateurs.
- Réponse réseau perdue après enregistrement : le même identifiant est renvoyé, sans afficher le paiement comme confirmé entre-temps. Création hors ligne puis reprise au retour du réseau.
- Mode libre : ouverture réelle sans connexion malgré une ancienne session privée ; création hors ligne, rechargement et reprise de la même file avec le même identifiant d’appareil.
- Accès libre PostgreSQL : lecture métier et paiements autorisés, comptes et réglage d’ouverture protégés, désactivation immédiate côté serveur.
- CSV échappé et protégé contre les formules injectées ; vrai classeur XLSX relu, cinq onglets, montants numériques et total des règlements réconcilié.
- PostgreSQL : RLS, accès anonyme refusé lorsque l’interrupteur est désactivé, membre non autorisé interdit, utilisateur non confirmé interdit, restrictions personnel/admin et journaux d’accès protégés.
- Paiement atomique, répétition identique acceptée sans doublon, réutilisation de clé avec un autre contenu refusée, conflit de version, surpaiement, verrou après paiement et clôture exacte.
- Sauvegarde des dix tables puis restauration sur une seconde base isolée, montants et réessai d’une ancienne clé vérifiés.

L’audit npm après correction des dépendances ne signale aucune vulnérabilité connue à cette date.

## Projet Supabase réel

Migrations additives installées dans le projet `wseewiaaygyzkalpslee`, région Paris. Les dix tables ont RLS ; les huit tables utiles à la synchronisation sont publiées dans `supabase_realtime`. Les écritures directes sont interdites à `anon` et `authenticated`. Une seule adresse initiale a été autorisée comme administrateur, séparément du code source public.

`database/integration-verification.sql` a été exécuté sur le serveur réel : commande, TVA, instantané, règlement mixte répété, conflit et surpaiement. La transaction a été annulée ; aucune donnée de test ne reste dans le restaurant. Les séquences peuvent conserver des écarts après cet essai, ce qui est normal pour une identité PostgreSQL.

L’analyse de sécurité ne signale aucune anomalie RLS ou SQL. Elle indique que la protection globale Auth contre les mots de passe compromis est désactivée ; ce réglage partagé n’est pas modifié pour ouvrir la caisse sans mot de passe. [Documentation Supabase](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection). `database/public-access-verification.sql` a aussi réussi sous le vrai rôle `anon` : commande, paiement mixte, répétition, conflit, surpaiement, TVA, lecture et absence de droits directs. Toutes ses données sont annulées à la fin.

L’analyse de performance signale uniquement des index encore inutilisés sur la base neuve ; ils sont conservés pour les clés étrangères et les accès futurs.

## Interface

Aperçu vérifié dans le navigateur : commandes, ticket existant, encaissement partiel mixte simulé et tableau comptable. Formats contrôlés : ordinateur, iPad 1024 × 768 et iPhone 390 × 844. Le ticket mobile s’ouvre au-dessus de la carte ; les catégories et commandes défilent horizontalement et les tableaux disposent de leur propre défilement.

## À valider avec les appareils du restaurant

- En cas de retour au mode protégé uniquement : première inscription/confirmation d’adresse et SMTP.
- Synchronisation réelle entre deux appareils et interruption/reprise de leur réseau pendant un service d’essai.
- Carte réelle, taux de TVA et rapprochement des exports par la comptable.
- Première sauvegarde chiffrée externe et restauration réelle de ce dump après configuration des secrets. Le test automatique local ne remplace pas cet exercice d’exploitation.

## Correction des boutons de commande

Les deux boutons « Nouvelle commande » ouvrent un formulaire de table/commande libre. Fermer le formulaire conserve le ticket précédent. Un brouillon non envoyé est signalé avant remplacement. Sur mobile, la confirmation ouvre le ticket avec un bouton « Ajouter des produits » pour revenir à la carte.

Parcours contrôlé dans le navigateur : choix de Table 01, ajout d’un produit, quantité de 1 à 2, ouverture puis fermeture du second bouton « + » avec conservation du brouillon, enregistrement, modification de quantité et nouvel enregistrement. Les articles et totaux restent visibles après confirmation grâce au chargement du dernier instantané reçu. Contrôle complémentaire en 390 × 844 : commande libre nommée, ticket ouvert et bouton d’ajout visible. Toutes les commandes de ce parcours utilisent la démonstration locale.

## Passerelle — 17 novembre 2026

14 tests applicatifs, 20 contrôles caisse historiques, 14 contrôles PostgreSQL de passerelle (dont restauration des quinze tables) et 7 tests de migration Tables réussis. Les exemples d’exports utilisent une heure de référence fixe pour rester vérifiables après minuit à Paris.

Le parcours navigateur isolé a vérifié deux homonymes, une migration confirmée, l’ouverture de la seconde réservation avec son téléphone, sa date et sa table, la conservation de la même commande après réouverture, un article enregistré, les corrections dans les deux sens et la conservation d’une saisie pendant une correction concurrente. Les origines et données de test restent distinctes des applications réelles. La migration réelle des données locales doit être confirmée sur les appareils du restaurant.

## Encaissements successifs — 17 novembre 2026

La fenêtre reste ouverte après chaque versement confirmé. Sur une addition de 349 €, un versement CB de 49 € affiche immédiatement un solde confirmé de 300 €, puis permet de saisir le versement suivant avec la nouvelle version de la commande. Les totaux CB/espèces et l’historique proviennent uniquement des paiements présents dans l’instantané confirmé. Un accusé d’écriture dont l’instantané est retardé garde le formulaire verrouillé jusqu’à réception des paiements attendus.

16 tests applicatifs et 34 contrôles PostgreSQL réussis, compilation TypeScript et build Vite inclus. Deux tests supplémentaires couvrent les versements 49 € CB, 100 € espèces et 200 € CB sur la même commande, sa clôture exacte et le rendu du récapitulatif sans les paiements d’une autre commande.

Parcours navigateur avec le véritable moteur d’opérations et une base PostgreSQL temporaire isolée : double clic sur 49 € (un seul paiement), retard d’instantané (aucune déduction anticipée), versement de 100 € dont la réponse est perdue (même identifiant rejoué, une seule écriture), correction concurrente du solde (saisie conservée, validation bloquée avant acceptation explicite), puis règlement mixte final. La même fenêtre affiche la table entièrement encaissée, les modes de règlement, les articles et l’historique. Réouverture depuis « Réglées → Détail » contrôlée. Formats ordinateur, iPhone 390 × 844 et iPad 1024 × 768 vérifiés. Aucun paiement fictif n’a été envoyé au projet Supabase du restaurant.

## Utilisation iPhone et Mac — 17 novembre 2026

Boutons principaux et quantités agrandis à au moins 44 px. Sur téléphone, les encaissements utilisent des fiches avec solde et bouton accessibles sans défilement horizontal ; les statistiques passent après ces fiches. Les fenêtres Mac étroites utilisent aussi ces fiches. Une table ouvre directement son ticket sur téléphone et « Ajouter des produits » ramène à la carte. Les changements d’onglet reviennent en haut de page. Les marges réservées aux zones système, les champs de 16 px sur téléphone et le suivi de `visualViewport` adaptent les panneaux à l’espace visible sans désactiver le zoom utilisateur.

Les fenêtres modales ont un titre accessible, un bouton de fermeture restant visible et un défilement indépendant. Dans une fenêtre Mac de faible hauteur, les articles défilent dans le ticket et les actions restent accessibles. Les notifications mobiles sont décalées pour laisser le bouton du ticket libre.

Parcours de démonstration vérifiés dans le navigateur aux formats 320 × 568, 390 × 844, 900 × 600 et 1280 × 720 : ouverture de table, ajout de quantité, enregistrement, nouvelle commande libre, ajout d’un produit et validation, ouverture d’encaissement et versement partiel dans la même fenêtre. Une hauteur réduite à 390 × 420 confirme que les champs et la validation restent accessibles par défilement ; cela simule un espace réduit et ne remplace pas un essai du clavier sur un iPhone physique. Les 16 tests applicatifs et les 34 contrôles PostgreSQL restent réussis. Aucun changement de schéma ni de droits d’accès.

## iPad portrait et paysage — 17 novembre 2026

Entre 701 et 950 px, la carte occupe toute la largeur disponible avec trois colonnes de produits, et le ticket s’ouvre dans un panneau de 420 px avec de grands boutons. La sélection d’une table ouvre ce panneau ; un bouton fixe permet de retrouver le ticket. À partir de 951 px, la carte et le ticket sont affichés côte à côte. Les champs restent lisibles à 16 px dans le mode portrait compact.

Contrôle dans le navigateur à 768 × 1024 et 1024 × 768 : ouverture de Table 06, quantité de burrata de 2 à 3, enregistrement à 134 €, rotation en paysage, versement CB de 49 €, puis rotation en portrait. La même fenêtre affiche 49 € déjà encaissés et 85 € restants, avec l’historique et les boutons accessibles. Les 16 tests applicatifs et la compilation réussissent ; les contrôles PostgreSQL sont aussi exécutés par la publication automatique. Ces essais utilisent les formats iPad dans le navigateur et des données fictives.


## Reprise des tickets bloqués — 17 novembre 2026

Le ticket différencie une réponse réseau inconnue d’un refus explicite PostgreSQL. Une réponse inconnue reste dans la file et se vérifie avec le même identifiant ; aucune suppression ni nouvelle clé de paiement n’est autorisée. Un refus affiche sa cause et une action de reprise sur le ticket, le règlement ou la table. La tentative refusée est archivée dans le magasin IndexedDB `cache` (`rejected:<id>`) avant son retrait atomique de la file. Les archives restent propres à l’appareil.

Le sélecteur des nouveaux tickets indépendants propose les clients propres à Caisse ; un ancien ticket refusé pour association à un client de réservation peut reprendre sans cette association, en conservant ses articles. Les refus d’autosauvegarde attendent une correction utilisateur avant un nouvel envoi.

Sept régressions moteur supplémentaires couvrent le refus persistant, le conflit sans écrasement, la réponse de paiement perdue, les envois simultanés, le verrou d’un autre onglet, la rafale Realtime et la confirmation reçue dans un autre onglet. `npm run check` : 29 tests applicatifs et 61 vérifications PostgreSQL, restauration comprise.


## Carte partagée et retrait des tables — 17 novembre 2026

Les rubriques sont Plats, Vins, Cocktails, Boissons et Alcool. Les anciens produits Entrées/Desserts restent conservés et apparaissent parmi les plats. Le prix, la TVA et le groupe comptable restent propres au produit et indépendants de sa rubrique.

Les flèches de Carte & TVA envoient une opération `reorder_products` persistée avant le réseau. Le classement versionné par rubrique dans Supabase est la source de vérité des commandes et des paramètres. Une ancienne préférence locale n’est importée automatiquement que si aucun classement serveur n’a encore été défini ; une comparaison de version empêche l’écrasement concurrent. Une réponse inconnue garde son identifiant d’origine.

`test:catalog` vérifie aussi les retraits : texte de confirmation, conservation des soldes et règlements, disparition après libération, réemploi du nom, droits, concurrence et restauration. Les scénarios UI sont exécutés sur une caisse PostgreSQL embarquée isolée, avec des données fictives. Aucun ticket ni paiement réel de production n’est utilisé pour ces tests.

Validation finale de cette évolution : 34 tests applicatifs et 76 contrôles PostgreSQL (dont 15 pour le classement, le retrait et leur restauration), soit 110 contrôles. Les tests antérieurs de salle ont été adaptés à la disparition du carré après libération ; les vérifications des paiements et des historiques sont conservées.

## Optimisation du navigateur iPad — 17 novembre 2026

La salle et les produits occupent le même panneau de défilement. Entre 951 et 1366 px, le ticket dispose d’une colonne de 340 px, avec un total et un bouton de validation restant à l’écran pendant le défilement de la carte. La recherche et les rubriques restent accessibles en haut du panneau. La liste des commandes peut être dépliée avec la flèche à côté de son titre ; les tables restent directement accessibles dans la salle.

Entre 701 et 950 px, la carte utilise trois colonnes et un bouton Ticket permanent. Le panneau de ticket est élargi à 520 px et se ferme par son bouton, par le fond ou avec Échap. Les champs utilisent 16 px et les actions tactiles font au moins 44 px ; les quantités et les principales actions font 48 px. Les fiches Carte & TVA passent en cartes à deux colonnes jusqu’à 1100 px, puis une colonne sur iPhone. Les prix, références, taux et flèches de classement restent disponibles. Les encaissements utilisent des fiches jusqu’à 1366 px.

Parcours contrôlés avec le véritable moteur et une base de données locale isolée : création et autosauvegarde, validation du service, versement CB de 49 € sur 349 € et solde confirmé de 300 €, changement de table, commande libre, quantité de 1 à 2, longue désignation, défilement d’une carte de 17 produits, ouverture et enregistrement d’une fiche article. Aucun test n’a créé de commande ou de paiement dans la caisse réelle.

Formats vérifiés dans le navigateur : 768 × 1024, 820 × 1180, 1024 × 768, 1180 × 820, 1024 × 1366, 1366 × 1024, ainsi que 390 × 844 et 1440 × 900. Aucun débordement horizontal de page ; la validation reste à l’écran dans les formats à deux panneaux. Un formulaire en 820 × 620 reste défilant dans la zone visible, avec les champs à 16 px et son enregistrement accessible. Ces contrôles de dimensions et d’espace réduit ne remplacent pas un essai du clavier et de Safari sur un iPad physique. Aucun changement du schéma Supabase, des droits ou des opérations financières.

## Lecture intégrale de l’addition — 18 novembre 2026

Le ticket utilise une seule zone de défilement : les articles n’ont plus de hauteur maximale ni de défilement imbriqué. Les noms et références passent sur plusieurs lignes. Le bloc « Table et client » est replié lorsqu’il y a des articles et reste modifiable en le dépliant. Le total reste accessible en bas et les informations HT/TVA sont regroupées pour laisser plus de place à la liste. Un changement de commande remet le ticket au début.

Le bouton « Addition complète » ouvre une grande fenêtre contenant chaque ligne du brouillon courant, sa quantité, son prix unitaire TTC, son taux de TVA, sa référence et son cumul. La fenêtre utilise un seul défilement jusqu’aux totaux. Les quantités et corrections utilisent les mêmes actions et blocages que le ticket ; aucun nouveau flux d’enregistrement ni de paiement. Les opérations non confirmées restent signalées. Échap ferme la fenêtre active sans fermer en même temps le ticket situé derrière.

Tests applicatifs : 36 réussis, dont deux contrôles de liste longue et de verrouillage après règlement. Parcours navigateur avec 18 lignes fictives, dont un nom de 100 caractères : accès au dernier article, quantité de 3 à 4 et cumul de 81 à 108 €, total de 387 à 414 €, ouverture d’une correction sans modifier les données réelles. Formats 820 × 1180, 768 × 1024, 1024 × 768 et 390 × 844 : les 18 lignes sont présentes et aucun défilement horizontal de la fenêtre. Les sauvegardes, historiques et calculs financiers existants sont conservés.

## Services datés et nouvelle salle — 28 novembre 2026

50 tests applicatifs et 97 contrôles PostgreSQL réussis (76 contrats historiques, 21 contrôles du schéma courant), compilation TypeScript et build Vite réussis. Les anciens scripts de passerelle/salle/carte restent exécutés contre leur schéma historique ; `test:services` installe toutes les migrations et couvre le comportement courant.

Vérifications nouvelles : isolation des services et copie des tables sans tickets, dates passées/futures, paiements après minuit, reprise de deux files hors ligne avec leur contexte, ordre service → table → ticket, rattachement explicite d’une ancienne opération sans modifier son corps, idempotence après réponse perdue, concurrence, paiement 49 € puis 300 € sur 349 €, libération automatique et nouveau ticket, refus de clôture impayée ou périmée, bilan multirates TVA et CB/espèces, rôles/RLS, immuabilité après clôture, réessai après restauration et compatibilité de la passerelle existante. Les exports CSV/Excel conservent la date commerciale et l’heure réelle du règlement.

La sauvegarde préalable réelle a été déchiffrée et restaurée en base isolée, puis migrée avec conservation des 24 commandes, 79 lignes, 33 règlements (715 400 centimes) et 29 réservations. Aucun paiement fictif n’a été envoyé à la caisse réelle. Une sauvegarde privée additive est installée dans le projet ; la migration fonctionnelle est prévue juste avant la publication, avec contrôle des empreintes financières.

**Limite de validation visuelle** : le contrôle du navigateur intégré renvoie « The browser access host is unavailable », y compris après réouverture de son onglet. La capture native Chrome était également indisponible. Le propriétaire a choisi de rétablir le navigateur intégré ; aucun navigateur automatisé alternatif n’est utilisé. La nouvelle interface, ses dimensions et le parcours complet ne sont pas présentés comme testés. Après ouverture de l’aperçu local, le propriétaire a demandé explicitement le déploiement. La publication s’appuie sur les 147 contrôles automatisés et cette autorisation ; cette limite visuelle reste consignée.

## Cumul discret près de la connexion — 28 novembre 2026

Le cumul TTC confirmé des tickets non annulés du service sélectionné est masqué par des étoiles. Un appui le montre pendant deux secondes ; un nouvel appui réarme le délai. Perte de focus, onglet caché ou changement de service rétablissent le masquage. Le montant n’apparaît pas dans le HTML ni dans les libellés accessibles à l’état masqué. Les tickets encore impayés sont inclus dans ce cumul ; les encaissements gardent leur indicateur comptable distinct.

Quatre contrôles supplémentaires vérifient le masquage initial, le délai exact et ses réarmements, le nettoyage des rappels et la somme hors annulations/autres services. Compilation réussie. L’interface attend le même rétablissement du navigateur intégré que les services datés.

## Livraison et dernier ajustement de salle

La CI GitHub de la finalisation initiale et les deux publications principales ont réussi. La migration `professional_cash_and_backups` a été appliquée après validation Supabase. Les 33 paiements historiques totalisant 715 400 centimes ont exactement la même empreinte complète qu’avant : `4ec31ca0d8bff164364013040d533945`. Les 20 articles d’origine sont toujours présents et actifs ; les tarifs et taux ne sont pas réinitialisés.

L’Edge Function de sauvegarde refuse les POST sans identité (HTTP 401). L’identité GitHub OIDC a ensuite réellement préparé, chiffré et confirmé l’artefact externe. Une panne d’upload a testé l’alerte et la reprise avant la confirmation réussie. La restauration de l’archive GitHub réelle porte sur 21 tables, avec réessai financier sans doublon. Realtime de production : abonnement SUBSCRIBED sans écriture ni paiement fictif.

Dernier ajout demandé : Renommer et Occupée/Disponible sur chaque table, état manuel persistant, libération conservant le ticket impayé dans Encaissements, réutilisation sans écrasement et bouton Encaissement ouvrant directement les règlements. Une ancienne action de salle ne peut pas libérer une occupation ultérieure ; payer l’ancien ticket ne libère pas le nouveau. La copie des conflits est validée dans IndexedDB avant de charger la version serveur. Une opération arrivée pendant la lecture finale d’un précédent envoi part immédiatement, sans attendre le minuteur et sans rejouer un paiement déjà tenté.
