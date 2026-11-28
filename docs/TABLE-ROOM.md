# Tables autonomes de Dipsy Caisse

L’application existante s’ouvre depuis https://steven77726.github.io/DIPSY-CAISSE/ sans `reservation_id` ni session Dipsy Tables. Elle utilise son client Supabase, son stockage local et son propre abonnement Realtime. Aucun fichier de Dipsy Tables n’est modifié. Les anciennes fiches et réservations restent conservées.

Dans Commandes, « Créer une table » ajoute une table propre à la caisse. Sélectionner une table puis « Renommer » permet un nom personnalisé. L’identifiant UUID reste stable ; le nom n’est jamais une clé de liaison. Les anciennes tables liées à la passerelle gardent leur historique et ne deviennent pas des tables autonomes.

## Couleurs et cycle

- Vert : table libre, immédiatement disponible.
- Rouge : ticket en préparation, table occupée.
- Orange : commande validée, restant à encaisser ; un versement partiel conserve l’orange.

Les filtres Toutes, Libres, Occupées et À encaisser suivent le service sélectionné. Le compteur donne les tables disponibles, en écartant aussi une saisie locale ou une création non confirmée. Les mises à jour des autres appareils arrivent par Supabase Realtime.

Le règlement intégral clôture automatiquement l’occupation et conserve la table active. Une nouvelle commande sur cette table reçoit un nouvel UUID : le ticket précédent et ses paiements restent intacts. « Anciens tickets » sur une table permet de retrouver les tickets du service, leur détail et leurs règlements. Les annulations sans paiement libèrent aussi l’occupation.

Le retrait volontaire « Supprimer » reste une opération distincte, avec confirmation écrite ; il archive le carré sans effacer son ticket, même impayé. Le solde reste accessible dans Encaissement.

## Enregistrement automatique et concurrence

Chaque table conserve un brouillon distinct dans le stockage local de la caisse. Un changement de table n’abandonne pas le ticket. Les modifications sont envoyées automatiquement après 650 ms ; les brouillons des tables quittées sont également traités. Le stockage local est écrit avant tout envoi. Une réponse tardive ne remplace jamais une saisie plus récente. Les anciens brouillons de session sont repris sans effacement.

Les états de couleur proviennent de `caisse_snapshot()` confirmé par Supabase. Une opération locale ou en attente reste signalée explicitement. La file IndexedDB renvoie la même clé après une coupure ou une réponse perdue. Les anciennes versions sont refusées, sans écrasement silencieux.

`caisse_table_sessions` conserve l’occupation et son ticket. Un index unique partiel interdit deux occupations actives pour la même table. Les opérations de table sont sérialisées avec les commandes et paiements ; la libération vérifie à la fois la version d’occupation, celle du ticket et son solde exact. Les RPC contrôlent les droits, les écritures REST directes restent interdites et RLS filtre les lectures. Aucun secret serveur n’est envoyé au navigateur.

## Services et vérification

Chaque service possède ses propres UUID de tables. Copier une salle vers un autre service crée de nouvelles tables vides, avec une référence d’origine, sans déplacer les tickets. Les libellés peuvent être identiques dans deux services. Les tables historiques sont réparties par date lors de la migration, avec conservation de leur identifiant d’origine.

`test:services` vérifie le cycle actuel (occupation, attente, paiement partiel/intégral, libération automatique, réemploi, isolation et clôture). Les anciens tests de salle vérifient également les contrats historiques avant la migration des services. Les tickets existants et paiements ne sont jamais supprimés.

## Retirer n’importe quelle table de la salle

L’action « Supprimer » exige la saisie de `supprimer`, y compris pour une table vide ou déjà payée. Elle archive la table et clôture son occupation, sans supprimer ni annuler le ticket. Un solde impayé reste dans Encaissement et peut toujours être réglé ; les montants et la TVA restent inchangés. La caisse contrôle les versions de la table, de l’occupation et du ticket avant tout retrait. Une modification concurrente exige une nouvelle vérification. Le carré reste visible tant que le serveur n’a pas confirmé. Une répétition avec le même identifiant retourne le même résultat.

La désactivation directe par `save_table` est refusée pour une table active : le retrait passe toujours par la confirmation dédiée. Les tables liées à Dipsy Tables ne sont pas modifiées. Les anciens brouillons d’une table retirée restent conservés localement et leur envoi automatique est arrêté.
