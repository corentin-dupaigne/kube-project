## Architecture finale

```
Navigateur ──HTTPS──> Ingress Nginx ─┬─ /    ──> frontend (Nginx)
                                     └─ /api ──> backend (FastAPI) ──> postgres ──> PVC

Prometheus ──/metrics──> backend             Grafana ──> Prometheus
Fluent Bit ──logs des pods──> OpenSearch <── OpenSearch Dashboards
Vault ──utilisateurs temporaires──> postgres
```

| Namespace | Contenu |
|---|---|
| `todolist` | frontend, backend, Ingress, certificat |
| `db` | Postgres et son volume |
| `ingress-nginx` | Ingress Controller |
| `cert-manager` | génération des certificats |
| `monitoring` | Prometheus, Alertmanager, Grafana |
| `logging` | OpenSearch, OpenSearch Dashboards, Fluent Bit |
| `vault` | Vault |

L'utilisateur accède à l'application en HTTPS à travers l'Ingress Nginx. Celui-ci envoie les requêtes qui commencent par `/api` au backend et toutes les autres au frontend. La connexion chiffrée s'arrête à l'Ingress, et le trafic circule ensuite en HTTP à l'intérieur du cluster.

Le backend enregistre ses données dans Postgres. Comme la base se trouve dans un autre namespace, il la contacte avec le nom complet de son Service, `postgres.db.svc.cluster.local`.

La capture suivante montre l'ensemble des pods du projet en cours d'exécution, ainsi que les volumes utilisés par Postgres et OpenSearch.

![Pods et volumes du projet](images/pods.png)

## Architecture de fichiers

Tous les manifests se trouvent dans le dossier `manifests/`, avec un sous-dossier par type d'objet Kubernetes. Les outils installés avec Helm ne suivent pas cette organisation, car leur chart contient déjà la quasi-totalité de leurs manifests et il n'est pas possible de les répartir par type d'objet. J'ai donc préféré donner à chacun son propre dossier.

## Scripts

Chaque outil installé avec Helm possède un script `install.sh` dans son dossier, qui contient les commandes nécessaires à son installation. Un script global, `manifests/install.sh`, installe ensuite l'ensemble du projet dans le bon ordre. Il attend par exemple que Postgres soit prêt avant de déployer le backend, car celui-ci crée sa table au démarrage. Les images du frontend et du backend doivent être chargées dans kind avant de lancer ce script.

## Images du frontend et du backend

Les images du frontend et du backend ne sont pas publiées sur un registry. Je les charge directement dans le cluster kind, avec une version précise (`exam-kubernetes-backend:1.0` et `exam-kubernetes-frontend:1.0`) plutôt qu'avec le tag `latest`.

Ce choix vient d'un problème que j'ai rencontré. Quand une image utilise le tag `latest`, Kubernetes applique par défaut la politique `Always` et interroge le registry à chaque démarrage, même si l'image est déjà présente sur le nœud. Comme mes images n'existent pas sur Docker Hub, les pods restaient bloqués en `ImagePullBackOff`. Avec un tag précis, la politique par défaut devient `IfNotPresent` et Kubernetes utilise directement l'image du nœud. Cela permet aussi de savoir exactement quelle version est déployée.

## Token du ServiceAccount : monté uniquement dans le backend

Le frontend et le backend utilisent le même ServiceAccount, `todolist`. Par défaut, Kubernetes place le token de ce compte dans tous les pods qui l'utilisent. J'ai désactivé ce comportement sur le ServiceAccount, puis je l'ai réactivé uniquement dans le Deployment du backend avec `automountServiceAccountToken: true`. Cela fonctionne parce que le réglage du pod est prioritaire sur celui du ServiceAccount.

Le backend a besoin de ce token pour s'authentifier auprès de l'API Kubernetes et créer un pod avec `/api/test-pod`. Sans lui, la requête échoue avec une erreur `503`, même si le Role et le RoleBinding sont corrects. Le frontend, lui, n'appelle jamais l'API Kubernetes. Si un attaquant prenait le contrôle de ce pod, il n'y trouverait donc aucun token à utiliser pour créer des pods.

## CRD utilisés

| CRD | Fourni par | Utilisation |
|---|---|---|
| `Issuer` | cert-manager | Signe les certificats du namespace `todolist` (auto-signé) |
| `Certificate` | cert-manager | Demande le certificat de `app.localhost` |
| `ServiceMonitor` | Prometheus Operator | Indique à Prometheus où lire les métriques du backend |
| `PrometheusRule` | Prometheus Operator | Définit les 5 alertes du backend |

Pour le HTTPS, le `Certificate` décrit le certificat voulu et l'`Issuer` le signe. cert-manager range ensuite le résultat dans le Secret `app-localhost-tls`, que l'Ingress utilise pour chiffrer les connexions. cert-manager se charge aussi de renouveler le certificat avant son expiration.

Pour le monitoring, le `ServiceMonitor` demande à Prometheus de lire `/metrics` sur le port `http` du Service backend, et la `PrometheusRule` contient les alertes. Ces deux objets doivent porter le label `release: prometheus`, car Prometheus ignore ceux qui ne l'ont pas.

Prometheus découvre bien le backend grâce au `ServiceMonitor`, et la cible est à l'état `UP`.

![Cible du ServiceMonitor dans Prometheus](images/prometheus-servicemonitor.png)

Les 5 alertes de la `PrometheusRule` apparaissent dans le groupe `backend.rules`. Elles sont inactives, car l'application fonctionne normalement.

![Alertes du backend dans Prometheus](images/prometheus-alertes.png)

## Monitoring

Prometheus collecte les métriques du backend, par exemple le nombre de requêtes par méthode, route et code de statut.

![Métriques du backend dans Prometheus](images/prometheus-metriques.png)

Le dashboard fourni est importé dans Grafana et affiche ces métriques. Le panneau des erreurs 500 est vide, car aucune erreur n'a eu lieu pendant la période affichée.

![Dashboard Grafana](images/grafana-dashboard.png)

## Limites liées à Minikube

J'ai utilisé kind à la place de Minikube, ce qui m'a demandé quelques adaptations par rapport à l'énoncé.

Mon cluster kind n'expose pas les ports 80 et 443 sur la machine. Pour accéder à l'application, il faut donc passer par un port-forward vers l'Ingress Controller, puis ouvrir `https://app.localhost:8443`. Les images locales doivent également être chargées dans le cluster avec la commande `kind load docker-image`.

La collecte des logs a aussi demandé un changement. kind utilise containerd, qui ajoute une date et d'autres informations au début de chaque ligne de log. J'ai ajouté l'option `multiline.parser docker, cri` dans la configuration de Fluent Bit pour qu'il puisse lire ce format.

Enfin, le cluster ne contient qu'un seul nœud. Si celui-ci tombe, toute l'application devient indisponible.

## Postgres au lieu de CockroachDB

CockroachDB est une base de données distribuée. Elle devient intéressante quand on veut répartir les données sur plusieurs machines, pour supporter une forte charge ou pour continuer à fonctionner quand l'une d'elles tombe en panne.

Ce n'est pas le cas de ce projet. Le cluster n'a qu'un seul nœud, donc tous les réplicas de CockroachDB seraient sur la même machine et tomberaient en même temps qu'elle. L'application ne contient qu'une seule table et reçoit peu de trafic, ce qu'un Postgres classique gère sans difficulté. CockroachDB aurait ajouté un opérateur à installer et consommé plus de ressources, sans réel bénéfice.

Ce choix a tout de même une contrepartie. Si le pod Postgres tombe, l'application est indisponible jusqu'à son redémarrage. Les données, elles, sont conservées grâce au PVC.

## StatefulSet pour Postgres

J'ai déployé Postgres avec un StatefulSet plutôt qu'un Deployment. Lors d'une mise à jour, un Deployment démarre par défaut le nouveau pod avant d'arrêter l'ancien. Deux instances de Postgres pourraient alors utiliser le même volume en même temps, avec un risque de corruption des données. Un StatefulSet arrête d'abord l'ancien pod, ce qui évite ce problème.

Le nombre de réplicas reste à 1, car Kubernetes ne copie pas les données d'un pod à l'autre. Avoir plusieurs Postgres demanderait de configurer la réplication dans la base elle-même.

## Versions fixées

Les versions de toutes les charts Helm sont fixées dans les scripts d'installation. Sans cela, Helm installerait la dernière version disponible, et le résultat pourrait changer d'une installation à l'autre.

## Certificat auto-signé

Le certificat de l'application est auto-signé. Une autorité publique comme Let's Encrypt doit pouvoir vérifier que l'on possède le domaine, ce qui est impossible avec un nom local comme `app.localhost`. Le navigateur affiche donc un avertissement à la première visite, mais la connexion est bien chiffrée.

L'application est accessible en HTTPS à travers l'Ingress.

![Application en HTTPS](images/app-https.png)

La commande `curl` confirme que l'Ingress présente bien le certificat de `app.localhost` généré par cert-manager.

![Certificat présenté par l'Ingress](images/https-certificat.png)

## Vault

Vault est installé en mode dev, comme demandé dans l'énoncé. Ce mode est pratique pour un TP, mais il ne convient pas à la production : il utilise un token `root` connu, il n'a pas de TLS et il garde toutes ses données en mémoire. Si le pod redémarre, la configuration est perdue et il faut la refaire.

Le rôle `ro` permet de générer des utilisateurs Postgres temporaires qui ont seulement le droit de lire les données. Ils sont valables 1 heure et peuvent être renouvelés jusqu'à 24 heures. L'intérêt est qu'un mot de passe volé cesse rapidement de fonctionner, contrairement à un mot de passe fixe.

J'ai ajouté une instruction `ALTER DEFAULT PRIVILEGES ... REVOKE` aux revocation statements de l'énoncé. Postgres refuse de supprimer un utilisateur qui possède encore des privilèges par défaut, et les comptes expirés se seraient donc accumulés dans la base.

Le moteur `database` est activé, et sa connexion à Postgres est configurée.

![Secrets engines dans Vault](images/vault-secrets-engines.png)

![Connexion à Postgres dans Vault](images/vault-connexion-postgres.png)

Vault peut ensuite générer des identifiants temporaires avec le rôle `ro`.

![Identifiants dynamiques générés par Vault](images/vault-credentials-dynamiques.png)

En se connectant à Postgres avec ces identifiants, la lecture fonctionne, mais l'ajout et la suppression sont refusés.

![Test des droits en lecture seule](images/psql-read-only.png)

## Collecte de logs

Fluent Bit récupère les logs des pods et les envoie à OpenSearch. Le filtre fourni sélectionnait des conteneurs nommés `backend` et `frontend`. Je l'ai adapté aux noms utilisés dans mes Deployments, `exam-kubernetes-backend` et `exam-kubernetes-frontend`.

Les logs d'accès du frontend sont découpés en champs, ce qui permet de filtrer par méthode, par chemin ou par code de statut. Ceux du backend sont bien collectés, mais ils restent sous forme de texte brut. Le parser `uvicorn_access` de l'énoncé attend en effet une date au début de chaque ligne, et le backend n'en écrit pas.

Dans OpenSearch Dashboards, les logs peuvent être filtrés par namespace et par pod. Voici ceux du backend, puis ceux du frontend.

![Logs du backend](images/opensearch-backend.png)

![Logs du frontend](images/opensearch-frontend.png)

## Limites connues

Les Secrets Kubernetes sont encodés en base64, mais ils ne sont pas chiffrés. Toute personne qui a accès au dépôt peut donc lire les mots de passe. En production, il faudrait utiliser un outil comme Sealed Secrets ou SOPS.

Certaines étapes se font encore à la main après l'installation. Il s'agit de la configuration de Vault, de l'import du dashboard Grafana et de la création de l'index pattern dans OpenSearch Dashboards.
