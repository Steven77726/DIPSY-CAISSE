# Procédure de restauration actuelle

La procédure de cette version est [BACKUPS.md](BACKUPS.md). Elle remplace le workflow ancien dépendant des secrets manuels décrit dans les notes historiques ci-dessous. Les copies de migration et leurs clés restent privées.

---

# Sauvegarde et restauration

## Périmètre

Une sauvegarde caisse cohérente doit inclure toutes les tables `public.caisse_*`, notamment `caisse_operations` (clés d’idempotence) et `caisse_events` (historique), ainsi que `caisse_runtime` (mode d’accès et acteur technique). Une copie de paiements sans leurs clés d’opération pourrait autoriser la duplication d’un ancien envoi après restauration.

`scripts/backup.sh` crée un dump PostgreSQL de données cohérent, limité aux tables de la caisse et chiffré avec une clé publique age. Les paramètres `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD`, `PGDATABASE` et `AGE_RECIPIENT` viennent du gestionnaire de secrets. Utiliser PostgreSQL client 17 ou ultérieur compatible avec le serveur. Le dump ne modifie aucune table. La clé privée de déchiffrement se conserve hors de GitHub et hors de la caisse.

Le workflow `backup.yml` est fourni pour une exécution à 03:15 UTC chaque jour. Il est **désactivé par défaut** : renseigner les secrets `CAISSE_PGHOST`, `CAISSE_PGPORT`, `CAISSE_PGUSER`, `CAISSE_PGPASSWORD`, la variable publique `CAISSE_AGE_RECIPIENT`, puis `CAISSE_BACKUPS_ENABLED=true`. La sortie est un artefact chiffré conservé 30 jours. Tester un lancement manuel et son déchiffrement avant de considérer cette sauvegarde comme opérationnelle. Surveiller les échecs et conserver une copie indépendante du compte GitHub.

Les identités Auth sont partagées avec les autres applications et ne sont pas incluses dans le dump caisse. Il faut aussi activer/vérifier les sauvegardes complètes du projet et, si adapté au plan Supabase, la restauration à un instant donné. Aucun abonnement payant ou PITR n’est activé par ces scripts.

## Exercice testé automatiquement

`npm run test:database` crée deux bases PostgreSQL embarquées isolées. Il crée des identités Auth de test, installe le schéma, crée une commande, effectue un paiement partiel mixte et le solde, copie les dix tables, puis restaure ces données sur la seconde base avec les mêmes identités. Il vérifie les lignes générées HT/TTC, les sommes, le nombre de lignes de chaque table et le réessai d’une ancienne opération : aucun paiement supplémentaire ne doit apparaître.

Ce test valide les invariants de restauration des données de la caisse, **pas** une restauration complète du service Supabase Auth ou un exercice réel de déchiffrement/pg_restore d’une sauvegarde de production. Ces deux exercices restent à réaliser après activation de la destination et des sauvegardes.

## Procédure de reprise

1. Suspendre les écritures et garder les appareils possédant une file d’opérations en attente. Noter l’heure de l’incident et le dernier commit déployé.
2. Choisir un point de sauvegarde et vérifier son empreinte. Déchiffrer dans un environnement administratif protégé.
3. Restaurer **d’abord sur un projet de test isolé**. Pour une perte complète du projet, restaurer la sauvegarde globale Supabase avec Auth avant la partie caisse. Pour un exercice limité à la caisse, préserver les UUID Auth référencés, y compris l’acteur technique sans mot de passe du mode libre.
4. Appliquer le schéma de la version correspondante sur une base de test préparée, puis restaurer toutes les tables du périmètre. Les colonnes générées des lignes sont recalculées ; restaurer aussi les séquences d’identité. Ne pas utiliser un TRUNCATE/CASCADE global sur le projet partagé.
5. Contrôler commandes, lignes, totaux TTC/HT/TVA, sommes CB/espèces, journaux et clés d’idempotence. Rejouer une ancienne opération de paiement : elle doit retourner son résultat sans nouvelle écriture. Vérifier RLS et les tables Realtime de la version restaurée.
6. Documenter le résultat et le temps de reprise ; faire valider le rapprochement par le responsable. Procéder ensuite seulement à une restauration réelle ciblée et contrôlée.
7. Reconnecter les appareils un à un. Vérifier chaque opération inconnue avec **son identifiant d’origine** ; ne jamais remplacer les identifiants d’une file issue d’avant l’incident. Traiter explicitement les opérations qui étaient postérieures au point restauré.

Objectifs de reprise à définir après choix de la sauvegarde : le workflow quotidien seul donne un point de reprise pouvant dater de 24 heures. Ce n’est pas une garantie de perte nulle.

## Avec la passerelle de réservation

Le périmètre courant comporte **quinze tables** : les dix tables caisse initiales, `caisse_reservation_cases`, `dipsy_tables_state`, `dipsy_reservations`, `dipsy_tables_imports` et `dipsy_bridge_operations`. Les scripts incluent les deux préfixes applicatifs. La source, la projection, les fiches et les clés d’opération doivent rester cohérentes. `npm run test:bridge` restaure ces quinze tables dans une seconde base isolée, vérifie leurs effectifs puis rejoue un paiement et l’ouverture d’une réservation sans créer de doublon. Les identités Auth sont toujours une dépendance de la restauration.

Les anciennes copies des appareils sont conservées avant la première migration. Si la version serveur recule après restauration, Tables demande une comparaison avec la copie locale ; il ne la remplace pas automatiquement. Voir [la procédure de passerelle](RESERVATION-BRIDGE.md).

## Tables autonomes de Dipsy Caisse

Le périmètre courant comprend aussi `caisse_table_sessions`, soit seize tables au total. Cette table associe chaque occupation à son ticket et conserve les dates de lancement et de libération. Elle doit être restaurée avec les commandes, opérations, paiements et événements. Le dump `caisse_*` l’inclut automatiquement. Appliquer aussi la migration `20261117152052_caisse_table_services.sql` avant la restauration des données.

`npm run test:bridge` comprend un exercice supplémentaire sur les seize tables : restauration des occupations, puis réessai d’une ancienne libération. Le ticket du service suivant reste occupé et aucun paiement n’est supprimé ou ajouté.


Le classement partagé est stocké dans `caisse_product_order`, avec sa version et son journal `reorder_products`. Il fait partie du dump `caisse_*`. Le test `npm run test:catalog` restaure également le classement et les tables archivées, puis rejoue leurs opérations sans changer les paiements ni masquer un service ultérieur.

## Sauvegarde préalable aux services datés — 28 novembre 2026

Avant cette évolution, une copie MVCC de toutes les données caisse et passerelle a été conservée dans `caisse_private.migration_backups`, inaccessible aux rôles navigateur et hors API publique. Une copie chiffrée AES-256/OpenPGP a été téléchargée dans le répertoire local privé `backups/`, exclu de Git, avec clé séparée et empreinte. Son déchiffrement et son empreinte ont été vérifiés. Ne jamais publier ce répertoire ni sa clé. Une seconde copie cohérente est prise par la migration sous verrou juste avant ses modifications.

La copie préalable réelle a été restaurée sur PostgreSQL embarqué isolé, puis migrée : 24 commandes, 79 lignes, 33 règlements, 715 400 centimes et 29 réservations conservés. La vérification compare les lignes et paiements, les attributs financiers des commandes, les anciennes opérations et toutes les sources de réservation. Commande administrative locale : `node scripts/verify-service-upgrade.mjs backups/pre-services-20261128.json`. Ce fichier contient des données privées et n’est pas fourni dans GitHub.

`npm run test:services` restaure aussi le schéma courant et ses données fictives dans une seconde base, incluant services ouverts/clôturés, occupations, bilans figés et clés d’idempotence. Le réessai d’un paiement et d’une clôture ne crée aucune ligne supplémentaire. Ce test ne remplace pas une restauration complète du service Supabase Auth.

Le périmètre public courant comporte 19 tables caisse/passerelle, dont `caisse_services` et `caisse_service_closures`. Le dump `caisse_*` les inclut automatiquement. Préserver les identités Auth, les contraintes différées, les colonnes générées et les séquences d’identité. La copie administrative privée de migration doit être conservée séparément du dump public. Ne jamais tronquer le projet partagé pour restaurer seulement la caisse.

Les sauvegardes externes nocturnes restent conditionnées aux secrets et à l’activation du workflow décrits plus haut. La copie préalable à cette migration est effective ; aucun abonnement PITR ni automatisme externe n’est présenté comme activé.
