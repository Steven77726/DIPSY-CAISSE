# Architecture

React, TypeScript et Vite ; client Supabase épinglé ; ExcelJS chargé uniquement lors d’un export Excel. Le service worker met en cache l’interface et ses ressources, jamais les requêtes Supabase Auth/API.

Le schéma contient `caisse_access`, `caisse_products`, `caisse_tables`, `caisse_clients`, `caisse_orders`, `caisse_order_lines`, `caisse_payments`, `caisse_operations` , `caisse_events` et `caisse_runtime`. Toutes les tables ont RLS. Les lectures métier sont accordées aux membres autorisés et, lorsque l’interrupteur serveur est actif, aux visiteurs sans compte. Les écritures directes sont révoquées.

Les RPC publiques sont des wrappers SECURITY INVOKER. Le code privilégié nécessaire aux transactions se trouve dans le schéma non exposé `caisse_private`, avec `search_path` vide, contrôle explicite `auth.uid()` et autorisation fraîche depuis l’adresse confirmée de `auth.users`. Aucune autorisation ne repose sur `user_metadata`.

`caisse_runtime.public_access` active intentionnellement la caisse publique. `caisse_public_access()` ne renvoie qu’un booléen. Un client Supabase distinct sans session ni persistance Auth traite les lectures, RPC et Realtime publiques ; une ancienne session privée mémorisée n’est jamais réutilisée pour ces opérations. Le serveur attribue au journal une identité technique sans identifiants de connexion. Les visiteurs peuvent administrer les produits et tables mais ne peuvent ni consulter ni modifier la liste des comptes, ni changer l’interrupteur serveur. Les protections transactionnelles sont identiques dans les deux modes.

Chaque navigateur conserve un UUID d’appareil et une file IndexedDB propre au mode public. Le chargement hors ligne reprend le dernier mode connu. Un changement vers la démo est refusé tant que des opérations attendent leur confirmation. L’identifiant d’appareil n’est qu’une indication d’origine non authentifiée.

Une mutation attend la validation de l’écriture IndexedDB. La RPC prend un verrou sur son identifiant, retourne la réponse déjà enregistrée en cas de réessai, puis verrouille la commande et vérifie sa version. Elle écrit la mutation, les paiements, le résultat idempotent et l’historique dans la même transaction. Le client retire l’opération locale seulement après une réponse serveur positive. Un identifiant existant avec un autre contenu est refusé.

Les événements Postgres Realtime déclenchent un rafraîchissement cohérent par une RPC de lecture MVCC. La reconnexion réseau, le retour au premier plan et un contrôle périodique reprennent la file. Les conflits restent conservés jusqu’à résolution explicite. Un brouillon rejeté peut être consulté avant abandon ; une opération dont le résultat est inconnu ne peut pas être abandonnée.

Le schéma initial préparait la connexion à Dipsy Tables avec `caisse_tables.external_table_id` et `caisse_orders.external_reservation_id`. La migration de passerelle ajoute quatre tables de source/journal et `caisse_reservation_cases`, des UUID et clés étrangères composites. [Le guide de passerelle](RESERVATION-BRIDGE.md) définit la source de vérité et l’activation après migration sur les appareils. Aucun droit n’est accordé sur l’ancien projet.

## Limites connues

- Pas de terminal bancaire intégré, remboursement, avoir, clôture de caisse fiscale ou impression de ticket en V1.
- Après un premier règlement, les articles sont verrouillés pour préserver les montants. Le solde peut toujours être payé.
- Les réglages de TVA sont explicites ; l’application ne décide pas du régime fiscal d’un produit. La ventilation des encaissements est un outil de rapprochement à valider avec la comptable.
- Le chargement initial utilise un instantané complet du restaurant. Prévoir pagination et agrégats serveur avant un historique volumineux.
- Une adresse désactivée est refusée immédiatement par la base. Les données déjà consultées hors ligne ne peuvent pas être retirées à distance d’un appareil déconnecté.
- La copie JSON de l’interface n’est pas une sauvegarde de reprise : elle exclut le journal `caisse_operations`. Une vraie sauvegarde doit conserver toutes les tables caisse, les sources de passerelle et les identités Auth correspondantes.
- Les sauvegardes nocturnes ne deviennent actives qu’après configuration des secrets dédiés et de la variable d’activation.

## Services datés — novembre 2026

`caisse_services` porte la date commerciale choisie, le nom, le statut et la version. Tables, commandes, paiements, occupations, opérations et événements portent un `service_id`. Les produits, classements et clients restent communs. Un service sélectionné est mémorisé par mode/acteur ; aucun changement automatique à minuit.

La migration prend une copie cohérente sous verrou avant la répartition, puis contrôle par empreintes que paiements, lignes, commandes financières, anciens corps d’opération et réservations sont inchangés. Les dates sources sont la date de réservation lorsqu’elle existe, sinon la création du ticket à Paris. Tous les services historiques restent ouverts. Une table partagée entre plusieurs dates reçoit des instances distinctes, avec `origin_table_id` et `legacy_table_id` pour retrouver le lien initial. Les fonctions et données sources Dipsy Tables restent inchangées.

`caisse_apply_service_operation(op, service_id)` capture le contexte séparément du corps historique de l’opération. Les réessais vérifient le même corps et la même liaison avant toute nouvelle écriture. Le client persiste ce contexte dans IndexedDB avant l’envoi, y compris hors connexion. Il attend la création confirmée du service et de la table avant d’envoyer leurs commandes. Une ancienne opération sans contexte est rattachée par son entité ou sa date d’origine ; si elle reste ambiguë, l’utilisateur doit choisir explicitement le service sans changer sa clé ni son corps.

Les triggers et clés étrangères refusent les croisements de services, verrouillent le service pendant une mutation et incrémentent sa version. La clôture compare cette version, exige les droits administrateur et le solde des tickets, puis écrit `caisse_service_closures` dans la même transaction que son journal. Son instantané complet et son empreinte SHA-256 sont immuables. Les anciens réessais déjà confirmés restent idempotents après clôture ; toute nouvelle mutation financière est refusée. Aucun flux de réouverture n’est exposé.

Une correction de métadonnées provenant de la passerelle existante peut encore actualiser nom/téléphone/date de réservation sans déplacer le ticket dans un autre service. Elle ne modifie jamais les montants ou le bilan de clôture figé. L’écran historique du service clôturé utilise cet instantané. Les données de réservation restent sous l’autorité Dipsy Tables.

Les livres de brouillons sont séparés par service, avec import conservateur des anciens livres sans les effacer. Les composants des services visités restent montés pour terminer les autosauvegardes après une bascule. Le ticket utilise une seule zone de défilement avec son total et son action fixés, plus une lecture plein écran ; l’ajout d’un article ramène automatiquement à sa ligne.

Le bouton discret « CA service » à côté de la connexion additionne les lignes TTC confirmées des tickets non annulés du service choisi, ouverts ou réglés. Il est masqué par défaut, révélé deux secondes après appui, puis masqué automatiquement, au changement de service, à la perte de focus ou lorsque l’onglet est caché. Ce cumul ne remplace pas le total des encaissements.
