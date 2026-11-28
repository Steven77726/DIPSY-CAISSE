# Sauvegardes chiffrées et restauration

## Mécanisme

Cette version remplace l'ancien workflow désactivé dépendant de secrets manuels. Le workflow `.github/workflows/backup.yml` utilise une identité GitHub OIDC éphémère. Aucun mot de passe de base et aucune clé de déchiffrement ne sont placés dans GitHub Actions.

L'Edge Function `caisse-backup` vérifie la signature, l'émetteur, l'audience, l'expiration, les identifiants numériques du dépôt/propriétaire, le chemin exact du workflow et sa branche principale. Sa seule autorité serveur est la clé Supabase fournie par l'environnement de l'Edge Function ; cette clé n'est jamais retournée. Les appels anonymes et les workflows d'autres dépôts/branches sont refusés.

Une demande quotidienne unique (date Paris) est créée lors de la relève du worker. Chaque clôture enregistre également une demande et sa copie dans la même transaction que le bilan. Une panne du réseau de sauvegarde ne fait pas disparaître la clôture ni sa copie en attente. Le snapshot comprend toutes les tables publiques `caisse_*` et `dipsy_*`, les fonctions, contraintes, index, politiques et informations Realtime, ainsi que les UUID Auth référencés. Il ne copie pas récursivement les anciennes sauvegardes ni les secrets d'Auth.

PostgreSQL chiffre la copie avec la clé publique RSA et AES-256/OpenPGP. Seule la clé publique est dans le schéma. Le worker vérifie le SHA-256 du fichier chiffré avant l'envoi à un artefact GitHub conservé 30 jours. Supabase marque le travail terminé uniquement après la confirmation de création de l'artefact ; URL et empreinte sont enregistrées. Les copies privées temporaires ne sont pas lisibles par les rôles navigateur.

Les travaux échoués ou dont le bail a expiré sont repris. Les copies non confirmées restent conservées. Un échec d'exécution ouvre ou actualise une issue GitHub sans données clients. Paramètres → Sauvegardes signale les échecs et retards ; il permet de demander une reprise. Le statut « terminé » ne doit pas être déduit de la seule création d'une demande.

## Fréquence et limites

La relève est programmée toutes les quinze minutes. Une clôture est capturée immédiatement en base ; sa copie externe attend la relève. Le job quotidien ne fournit pas un point de reprise continu : les opérations postérieures au dernier snapshot peuvent devoir être rapprochées avec les files locales. Les services Supabase PITR et les sauvegardes du fournisseur sont distincts de ce mécanisme.

GitHub peut retarder ses exécutions programmées et peut désactiver celles d'un dépôt public inactif pendant 60 jours. Une suppression manuelle du dépôt/des artefacts ou une suspension du compte casse la conservation attendue. Contrôler le voyant Sauvegardes et les notifications GitHub ; ce dispositif n'est pas un SLA. Pour une garantie de conservation indépendante et durable, prévoir une seconde destination administrée et surveillée. Les 30 jours techniques ne constituent pas la durée d'archivage fiscal.

## Clé de restauration

La clé privée et son certificat de révocation ont été générés localement dans le répertoire privé `backups/`, exclu de Git. **Copier `recovery-private-key.asc` vers un coffre chiffré distinct et conserver une seconde copie hors de ce Mac.** Sans cette clé, les artefacts chiffrés sont irrécupérables. Ne pas envoyer la clé par e-mail, ne pas la mettre dans le dépôt et ne pas la confier aux employés.

La copie préalable à l'intervention utilise une clé symétrique distincte, conservée dans `pre-professional-20261128.key`. Conserver la copie `.pgp`, cette clé et l'empreinte `.sha256` séparément.

## Exercice de restauration, uniquement en environnement isolé

1. Suspendre les écritures réelles uniquement si une restauration de production est envisagée ; sauvegarder les files locales de tous les appareils sans effacer IndexedDB. Conserver également un point de retour de l'état serveur actuel.
2. Télécharger l'artefact depuis l'exécution GitHub indiquée dans Paramètres → Sauvegardes. Vérifier son fichier `.sha256` (par exemple `shasum -a 256 -c fichier.sha256`).
3. Dans un environnement privé, importer la clé de récupération avec GnuPG puis déchiffrer : `gpg --import recovery-private-key.asc`, puis `gpg --output copie.json --decrypt copie.pgp`. Le JSON contient des données personnelles ; ne pas le publier. Comparer aussi son SHA-256 à `plain_sha256` du manifeste lorsque présent.
4. Installer les dépendances du dépôt et lancer `node scripts/verify-restoration.mjs /chemin/prive/copie.json`. Le script ne se connecte jamais à Supabase : il prépare le schéma courant dans PostgreSQL embarqué, restaure les lignes, séquences et clés d'idempotence, compare chaque ancien champ et rejoue un ancien paiement sans créer de doublon.
5. Vérifier effectifs, HT/TTC/TVA, CB/espèces, journaux, corrections, services et empreintes des clôtures, réservations et autorisations. Une ancienne clôture doit conserver exactement son JSON et son empreinte. Les colonnes générées sont recalculées.
6. Pour une restauration réelle, préparer un nouveau projet isolé, restaurer les UUID Auth nécessaires via une procédure administrateur Supabase, appliquer le schéma de la version sauvegardée puis ses migrations validées et restaurer uniquement le périmètre caisse/passerelle. **Ne jamais lancer un TRUNCATE/CASCADE global sur le projet partagé.** Faire valider le rapprochement et le plan de bascule avant toute écriture sur la production. Ce document n'autorise aucune suppression.
7. Reconnecter les appareils un à un, avec leurs identifiants d'opérations d'origine. Rapprocher les écritures postérieures au point restauré, sans recréer un paiement inconnu avec un nouvel identifiant.

Le snapshot applicatif contient des références Auth, pas les mots de passe, sessions, configurations OAuth ni l'intégralité du service Supabase Auth partagé. Une reprise complète du projet nécessite aussi la sauvegarde/procédure du fournisseur pour Auth et la configuration du projet. Les Edge Functions et workflows sont restaurables depuis le dépôt versionné.

## État de validation

Avant modification : copie cohérente des 19 tables existantes, chiffrée et téléchargée en privé ; déchiffrement, empreinte et restauration de chaque champ vérifiés (24 commandes, 79 lignes, 33 règlements, 29 réservations). La restauration sur le schéma étendu a également été vérifiée, avec réessai d'un ancien paiement sans duplication. Le chiffrement RSA natif PostgreSQL a été déchiffré avec la clé privée locale. Les tests isolés couvrent capture de clôture, reprises, baux, confirmation, empreintes invalides et absence de droits navigateur.

Activation vérifiée le 28 novembre 2026 : [exécution GitHub réussie](https://github.com/Steven77726/DIPSY-CAISSE/actions/runs/46144637751), artefact `15263073674`, créé le 28 novembre et expirant le 28 décembre (30 jours). L'archive réellement téléchargée possède le SHA-256 `f251e018f16b6f57fb317c01e9cd25286c2317dfea774ef9e4fe6e13787b3767`. Le chiffré interne et le JSON déchiffré ont chacun été vérifiés contre leur manifeste. Restauration isolée des 21 tables réussie, anciens champs identiques et ancien paiement rejoué sans doublon.

Le premier envoi a échoué parce qu'upload-artifact excluait le dossier masqué. L'alerte GitHub a été réellement créée ; aucune copie n'a été déclarée externe à tort. L'envoi inclut désormais explicitement le dossier contrôlé et marque les échecs pour reprise. La deuxième tentative a conservé exactement le même chiffré, a été confirmée et l'alerte a été clôturée. Le nom d'artefact inclut aussi le numéro de tentative pour permettre une relance après un accusé perdu.

La programmation toutes les quinze minutes est active. Les limites GitHub indiquées plus haut restent applicables ; aucun SLA ni archivage fiscal n'est revendiqué.
