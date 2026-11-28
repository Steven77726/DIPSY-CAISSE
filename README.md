# DIPSY CAISSE

Caisse de restaurant tactile et responsive : commandes, paiements partiels et mixtes, carnet clients, journal d’opérations et exports comptables CSV/Excel.

Application indépendante de Dipsy Tables. Les données réelles utilisent exclusivement les tables `caisse_*` du projet Supabase `wseewiaaygyzkalpslee` (Paris). Le mode démonstration utilise des données fictives dans la session du navigateur.

## Développement

Node.js 24 et npm sont nécessaires.

```sh
npm ci
npm run dev
npm run check
```

L’URL `/?demo=1` ouvre une démonstration sans compte. Les prix de cette démonstration ne sont pas la carte réelle du restaurant.

## Accès et enregistrements

L’URL canonique est https://steven77726.github.io/DIPSY-CAISSE/ . À la demande explicite du propriétaire, elle ouvre directement **la vraie caisse partagée, sans compte ni mot de passe**. Toute personne disposant du lien peut consulter les clients, commandes et règlements, modifier la carte et enregistrer des opérations. La gestion des comptes reste réservée aux administrateurs authentifiés.

- Accès libre activé uniquement pour DIPSY CAISSE par `database/public-access.sql`. Un interrupteur serveur permet de revenir au mode Supabase Auth avec adresses vérifiées et liste d’accès.
- RLS sur toutes les tables ; aucune écriture REST directe, y compris pour l’administrateur.
- Seule la clé **publishable** apparaît dans le navigateur. Aucune clé `service_role`.
- Paiements atomiques, verrou de commande, version attendue et identifiants d’opération uniques.
- File IndexedDB durable avant envoi ; une réponse perdue rejoue le même identifiant.
- Les opérations en attente restent signalées et sont exclues des chiffres confirmés.
- Les prix, noms, groupes et taux de TVA sont figés sur chaque ligne existante.
- Les commandes comportant un règlement sont verrouillées ; remboursements et avoirs ne font pas partie de cette V1.

## Déploiement

Le workflow GitHub Actions vérifie calculs, stockage, synchronisation et PostgreSQL, construit puis publie GitHub Pages après chaque push validé sur `main`. Les pull requests exécutent les contrôles sans publier.

Activer **Settings → Pages → Source → GitHub Actions** dans le dépôt. Le mode libre n’exige aucune inscription. Conserver les URL Supabase Auth existantes pour le retour éventuel au mode protégé. Voir [le guide de mise en service](docs/DEPLOYMENT.md).

## Comptabilité

Les indicateurs de CA et de TVA reposent sur la **date du service sélectionné**. Un règlement reçu après minuit conserve son service, avec son horodatage réel dans le journal. Les paiements partiels sont répartis au centime sur les lignes ; CB + espèces = total encaissé. Les paiements mixtes sont une ventilation de ces mêmes paiements, sans ajout au total.

Le CSV contient le journal détaillé des encaissements. Le classeur `.xlsx` contient Synthèse, Commandes, Lignes, Règlements, Ventilation TVA et Services. Les filtres utilisent la date du service ; les exports conservent aussi la création réelle des commandes et règlements. Les taux restent choisis explicitement par produit. [Règles officielles de TVA](https://entreprendre.service-public.gouv.fr/vosdroits/F22399).

## Passerelle Dipsy Tables

Le bouton **CAISSE** de chaque réservation ouvre sa fiche par UUID stable. Les informations de réservation font autorité dans l’état Dipsy Tables versionné sur Supabase. Les fiches liées exigent une authentification, même si la caisse sans réservation reste ouverte. Les données locales des anciens appareils doivent être migrées et vérifiées avant activation sur chacun d’eux. [Procédure, droits, conflits et restauration](docs/RESERVATION-BRIDGE.md).

## Exploitation

- [Mise en service et déploiement](docs/DEPLOYMENT.md)
- [Sauvegarde et restauration](docs/RESTORE.md)
- [Architecture et limites de la V1](docs/ARCHITECTURE.md)
- [Vérifications effectuées](docs/VALIDATION.md)

La procédure de restauration est vérifiée automatiquement sur PostgreSQL embarqué avec des données de test. Les sauvegardes nocturnes externes sont fournies mais nécessitent leurs secrets et leur activation ; elles ne sont pas actives par défaut.

## Tables de la caisse

L’accès direct sans paramètre est https://steven77726.github.io/DIPSY-CAISSE/. Dans Commandes : créer/renommer une table, toucher sa fiche pour ouvrir son ticket et valider pour lancer le service. Vert = libre ; rouge = occupée/en préparation ; orange = à encaisser. Un règlement intégral libère automatiquement la table sans retirer son carré ni son ancien ticket. Les articles sont enregistrés automatiquement et chaque table conserve son brouillon. Voir [le fonctionnement des tables](docs/TABLE-ROOM.md).

## Services par date

« Nouveau service » permet de choisir une date passée, présente ou future et de préparer plusieurs services. Chaque service conserve sa salle, ses tickets, encaissements et statistiques ; la carte, les tarifs et paramètres restent communs. Le dernier service choisi et ses brouillons sont repris après fermeture de l’application. Une opération en attente garde son service d’origine lors d’un changement de sélection.

La clôture exige un administrateur, une confirmation écrite, un service synchronisé et aucun ticket restant à régler. Son bilan HT/TTC/TVA et CB/espèces est figé en base, avec une empreinte SHA-256. Les services clôturés restent consultables et exportables, sans réouverture ni modification financière. Les anciennes données sont regroupées en services ouverts « Service existant » ; aucune clôture historique n’est inventée. Voir [l’architecture](docs/ARCHITECTURE.md).

À côté de la connexion, « CA service » masque par défaut le cumul TTC des tickets non annulés. Touchez les étoiles pour voir le chiffre pendant deux secondes. Ce cumul inclut les tickets encore à encaisser.
