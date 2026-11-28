# Finalisation de DIPSY CAISSE — 28 novembre 2026

## Utilisation

La navigation comporte Tables, Caisse, Historique et Comptabilité. Les paramètres restent accessibles. La carte, les tarifs, références, TVA et classements sont communs ; les tables et tickets appartiennent au service choisi. La date du service prime sur l'heure réelle des règlements après minuit.

Les articles sont conservés immédiatement dans le stockage local puis transmis automatiquement. On peut changer de table pendant cette transmission. Le voyant orange compte les tickets/opérations à confirmer ; le voyant vert exige une confirmation Supabase. Une perte de connexion ou un conflit est signalé en rouge. Ne pas effacer les données du navigateur pendant une opération inconnue.

Vert : libre ; rouge : occupée ; orange : à encaisser. Chaque carré propose « Renommer » et « Occupée / Disponible ». Une occupation peut être marquée sans créer de ticket. Le paiement intégral libère automatiquement la table. Une libération manuelle conserve intégralement le ticket impayé dans Encaissements, sans le solder ; la table peut recevoir un nouveau ticket. Les versions et l’identifiant d’occupation empêchent une ancienne action de libérer la nouvelle table. Un nouveau ticket utilise un nouvel identifiant. Historique → Tables libérées conserve le détail, les heures, durées et moyens de paiement. Le nombre de tables physiques est distinct des occupations terminées.

Le bouton « Encaissement » enregistre/vérifie le ticket puis ouvre directement les règlements, sans étape de validation de service. Le ticket utilise la hauteur disponible, garde le total et l'action d'encaissement visibles et propose « Tout voir ». Sur téléphone, « Ajouter des produits » revient à la carte. Le cumul du service près du voyant est masqué ; un appui le révèle pendant deux secondes. Ce masque visuel ne constitue pas un contrôle d'accès.

## Opérations protégées

Détails du ticket → Transférer / fusionner permet le transfert partiel, total ou la fusion vers une table du même service. Les deux tickets sont modifiés dans une seule transaction, avec contrôle de leurs versions. Tout ancien versement interdit le transfert, même s'il a ensuite été neutralisé. Les prix et taux des lignes restent figés. Un fractionnement peut arrondir HT/TVA différemment d'un centime entre les nouvelles lignes ; le TTC déplacé est toujours conservé exactement.

L'historique des règlements propose « Corriger » sur un service ouvert. Un motif est obligatoire. Une écriture distincte neutralise le paiement original, et un nouveau règlement le remplace si le montant corrigé est positif. Aucun paiement historique n'est modifié ni effacé. Le bilan utilise les règlements effectifs ; les exports conservent aussi le journal original et les corrections.

Les conflits ne sont jamais résolus en écrasant le serveur. « Charger la version serveur » archive d'abord la saisie locale. Paramètres → Brouillons permet de la consulter, la télécharger et préparer sa reprise sur la version courante. Un ticket payé/clôturé ou une opération inconnue ne peut pas être contourné par cette reprise.

La clôture exige l'absence de tickets ouverts et de modifications locales en attente, une connexion confirmée, une version de bilan à jour et la saisie « clôturer ». Elle fige les tickets, paiements, classifications et bilan. Aucun rôle applicatif, administrateur compris, ne peut modifier les finances d'un service clôturé.

## Bilans

Le bilan distingue les montants des tickets et les sommes effectivement encaissées. Les pourcentages et ventilations CB/espèces portent sur les encaissements confirmés. Un paiement mixte contribue une seule fois au total. Le fond initial et le comptage espèces sont facultatifs ; sans eux l'écart n'est pas inventé.

Les menus et bouteilles se déclarent dans la fiche produit (classification commerciale). La catégorie Cocktails classe par défaut les nouvelles lignes correspondantes. Aucun classement ne se déduit du taux de TVA. Les anciennes lignes non classées ne sont pas modifiées rétroactivement. Les quantités commerciales comptent les tickets intégralement réglés ; le CA commercial comprend les reçus partiels ventilés au centime.

CSV : journal ventilé des encaissements, avec règlements neutralisés à impact nul. Excel : synthèse, tickets, lignes, règlements effectifs, TVA, journal original, corrections, bilan, salle, catégories, tops et services. PDF : bilan de gestion multipage. Ces documents doivent être rapprochés par la comptable.

## Sécurité et obligations françaises

L'accès libre a été conservé à la demande du propriétaire. Toute personne disposant du lien et des paramètres publics peut consulter les données accessibles, saisir des opérations et exercer les droits d'administration de cette caisse partagée. L'auteur technique du journal identifie l'accès partagé, pas la personne physique. Le masque du CA et les contrôles de version ne compensent pas cette absence d'authentification nominative. Les secrets serveur et la clé privée des sauvegardes ne sont jamais envoyés au navigateur ni au dépôt.

DIPSY CAISSE n'est pas présenté comme certifié ou conforme fiscalement. La [FAQ DGFiP, mise à jour le 14 octobre 2026](https://www.impots.gouv.fr/professionnel/questions/quel-est-le-champ-dapplication-de-lobligation-de-detenir-un-logiciel-de), explique le champ d'application et les conditions d'inaltérabilité, de sécurisation, de conservation et d'archivage ; la justification peut relever d'un certificat ou d'une attestation individuelle de l'éditeur selon les règles applicables. Aucune attestation ni certification n'a été obtenue ou vérifiée pour cette application.

Écarts restant à traiter avant de revendiquer une conformité : validation du périmètre fiscal réel, attestation/certification appropriée, scellement et archivage fiscal opposables, politique de conservation conforme aux durées applicables, traçabilité individuelle et revue de la procédure de correction par un professionnel. Un hash de clôture et une sauvegarde à 30 jours ne prouvent pas, seuls, la conformité. Le caractère approprié de l'accès libre aux données clients doit également être apprécié par le responsable.

## Limites des essais

Les essais d'interface utilisent Chromium et WebKit isolés avec des dimensions Mac/iPad/iPhone ; ce ne sont pas des essais sur les appareils physiques. Supabase Realtime est simulé par des notifications locales sur une vraie base PostgreSQL embarquée pour les parcours de panne. Les règles SQL, transactions, contrôles de droits et réessais sont réellement exécutés. La connectivité Realtime de production est contrôlée séparément sans créer de paiement fictif.

Voir [VALIDATION.md](VALIDATION.md) pour les résultats et [BACKUPS.md](BACKUPS.md) pour l'état réel des sauvegardes.
