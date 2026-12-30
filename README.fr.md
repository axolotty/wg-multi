# WG-Multi

[English](README.md) | **Français**

Application de barre des menus macOS qui active **plusieurs tunnels WireGuard en même temps**, ce que l'application officielle ne fait pas (un seul tunnel à la fois).

- macOS 14 ou plus récent, Apple Silicon (arm64).
- Les tunnels sont lancés par un assistant root verrouillé ; le mot de passe administrateur n'est demandé qu'à l'installation de l'assistant, à sa mise à jour (« Mettre à jour l'assistant… »), à chaque import, et pour modifier, exporter ou supprimer un tunnel.
- Interface en français, anglais, espagnol, italien, allemand, chinois simplifié et japonais : l'app suit la langue de macOS, l'anglais sinon. Les traductions espagnole, italienne, allemande, chinoise et japonaise n'ont pas encore été relues par des locuteurs natifs : les corrections sont les bienvenues.
- Licence MIT.

## Installation

1. Télécharge `WG-Multi-X.Y.Z.zip` depuis la page [Releases](https://github.com/axolotty/wg-multi/releases) et décompresse-le.
2. Glisse `WG-Multi.app` dans `/Applications`. Les mises à jour depuis l'app ont besoin d'écrire dans le dossier où elle se trouve.

Rien d'autre à installer : ni Homebrew, ni bash. Les outils nécessaires (`bash`, `wg`, `wg-quick`, `wireguard-go`) sont dans l'app.

### Premier lancement (Gatekeeper)

L'app est signée « ad hoc » et n'est pas notarisée par Apple. Sur macOS 15 et plus récent, le premier lancement est bloqué :

1. Lance l'app une fois (elle est refusée).
2. Ouvre Réglages Système > Confidentialité et sécurité, descends jusqu'au message sur WG-Multi et clique sur « Ouvrir quand même ».

Alternative en terminal :

```
xattr -dr com.apple.quarantine /Applications/WG-Multi.app
```

Cette commande retire l'attribut de quarantaine : macOS ne vérifie plus l'origine de l'app. À n'utiliser que sur une app téléchargée depuis cette page Releases.

### Installer l'assistant

Au premier lancement, le menu propose « Installer l'assistant… ». Le mot de passe administrateur est demandé une fois. L'installation crée :

- `/usr/local/libexec/wg-multi/` (root:wheel, 755) : `helper` et `bin/` avec `bash`, `wg`, `wg-quick`, `wireguard-go`, copiés depuis l'app ;
- `/etc/wireguard` (root, 700), le dossier des configurations ; son contenu existant n'est pas modifié ;
- `/etc/sudoers.d/wg-multi` (0440, validé par `visudo`).

La règle sudoers a cette forme (`utilisateur` est ton compte) :

```
utilisateur ALL=(root) NOPASSWD: /usr/local/libexec/wg-multi/helper list, ... status, ... version, ... show *, ... up *, ... down *, ... keyid, ... challenge, ... signed *
```

Seules ces sous-commandes de l'assistant s'exécutent sans mot de passe : `list`, `status`, `version`, `show NOM`, `up NOM`, `down NOM`, ainsi que `keyid`, `challenge` et `signed` (Touch ID, voir « Sécurité » : `keyid` n'affiche que l'empreinte d'une clé publique, et `signed` n'agit que sur présentation d'une signature valide).

`import` n'est volontairement pas dans la règle : il écrit dans `/etc/wireguard` et demande donc toujours le mot de passe. L'assistant refuse d'ailleurs `import` s'il est lancé via `sudo`.

Quand l'assistant ou les outils installés diffèrent de ceux de l'app (par exemple après une mise à jour), le menu affiche « Mettre à jour l'assistant… (mot de passe administrateur) ». L'installation enregistre la version de l'app qui les a installés (`/usr/local/libexec/wg-multi/app-version`, propriété de root). L'installation y garde aussi une copie d'elle-même (`install.sh`), comparée comme l'assistant et les outils. Si les fichiers diffèrent alors que l'app n'est pas plus récente que cette version (comparaison de versions ; une version inconnue ou 0.0.0 ne compte jamais comme plus récente), ce n'est pas une mise à jour : les fichiers de l'app ont été modifiés depuis l'installation. Le menu affiche alors « Fichiers de WG-Multi modifiés… », qui avertit qu'il faut réinstaller WG-Multi depuis la page officielle avant de mettre à jour l'assistant ; la mise à jour quand même demande un second bouton explicite. Ce contrôle est une heuristique contre les modifications accidentelles ou naïves, pas une défense contre un logiciel malveillant qui viserait WG-Multi : lancé sous ton compte, il peut aussi changer la version écrite dans l'app.

Tant que l'assistant installé est plus ancien que l'app (ou que les fichiers de l'app ont été modifiés), les actions qui demandent le nouvel assistant sont bloquées : import (fichiers et app officielle), enregistrement dans l'éditeur (et renommage), export, suppression, activation et désactivation de Touch ID. Chacune affiche « Mets d'abord à jour l'assistant », avec un bouton qui lance la mise à jour de l'assistant. Activer et désactiver les tunnels fonctionne toujours. Au lancement, un assistant plus ancien est signalé une fois, par une alerte qui propose la mise à jour (elle contient des correctifs de sécurité).

## Utilisation

Le menu liste les tunnels de `/etc/wireguard` : `● nom  adresse  ↓reçu ↑envoyé` pour un tunnel actif, `○ nom  adresse` sinon. Un clic active ou désactive le tunnel. L'icône change quand au moins un tunnel est actif.

Autres entrées du menu :

- « Gérer les tunnels… » : ouvre la fenêtre de gestion des tunnels (voir ci-dessous)
- « Importer des configurations… »
- « Importer depuis l'app WireGuard… »
- « Ouvrir le dossier des configs »
- « Lancer au démarrage »
- « Rechercher les mises à jour » (devient « Mise à jour X.Y.Z disponible… » quand une version plus récente existe)
- « Quitter » (voir ci-dessous)

### Importer des configurations

Deux façons de reprendre les tunnels de l'app WireGuard officielle :

- **Export ZIP** : dans l'app officielle, menu Fichier > « Exporter les tunnels en Zip… » (« Export Tunnels to Zip… » en anglais), aussi dans le menu d'action de la liste des tunnels, puis « Importer des configurations… » et choisis le ZIP.
- **Import direct** : « Importer depuis l'app WireGuard… ». L'app officielle range chaque tunnel dans ton trousseau de session (élément « mot de passe générique », service `com.wireguard.macos`). WG-Multi liste ces éléments sans lire leur contenu, puis affiche les noms avec une case à cocher (toutes cochées). Pour chaque tunnel coché, macOS demande ton mot de passe de session, parfois plusieurs fois, car l'élément appartient à l'autre app. « Toujours autoriser » ajoute WG-Multi aux apps autorisées pour cet élément seulement (un tunnel à la fois), et cette autorisation est liée à la signature exacte de l'app : sans signature de développeur Apple, chaque mise à jour de WG-Multi la fait perdre. Pour plusieurs tunnels, l'export ZIP est donc plus simple (aucun mot de passe de session). Dans tous les cas, l'import n'est à faire qu'une fois : les tunnels restent ensuite dans WG-Multi. Un tunnel refusé est ignoré, les autres continuent. Si aucun tunnel n'est trouvé, un message l'indique.

Dans les deux cas, les règles ci-dessous s'appliquent (noms corrigés, liste blanche, un seul mot de passe administrateur pour le lot). Le contenu des configurations n'est ni journalisé ni conservé par l'app. Il ne passe jamais sur une ligne de commande (visible de tous les utilisateurs du Mac avec `ps`) : l'app l'écrit dans un dossier temporaire privé (700, fichiers 600), l'assistant le lit avec tes droits (`sudo -u` ton compte, jamais en root), puis le dossier est supprimé. La commande administrateur elle-même est transmise à `osascript` sur son entrée standard. N'active pas le même tunnel dans les deux apps en même temps.

- Plusieurs fichiers `.conf` et/ou archives `.zip` à la fois (l'export de l'app WireGuard officielle est un ZIP de fichiers `NOM.conf`). 64 fichiers au maximum par import, un seul mot de passe administrateur pour le lot.
- Chaque fichier : 65 536 octets au maximum, texte UTF-8, avec une section `[Interface]` contenant `PrivateKey` (une configuration vide ou incomplète est refusée, y compris par l'assistant).
- Dans un ZIP, seuls les fichiers `.conf` ordinaires sont pris, à toute profondeur ; liens symboliques, fichiers cachés et dossier `__MACOSX` sont ignorés. L'archive est décompressée avec tes droits dans un dossier temporaire privé, supprimé ensuite. Une archive de plus de 256 éléments ou de plus de 1 Mo une fois décompressée est refusée ; comme une archive peut mentir sur ses propres tailles, ces limites sont aussi appliquées pendant la décompression.
- Le nom du tunnel est le nom du fichier sans `.conf` : lettres, chiffres et `_=+.-`, 15 caractères au maximum, sans point au début. Sinon il est corrigé (accents retirés, autres caractères remplacés par `-`, raccourci à 15 caractères) ; un nom déjà utilisé reçoit `-2`, `-3`… Les noms corrigés et les fichiers ignorés sont listés avant l'import, qui peut être annulé.
- Un fichier en échec n'empêche pas l'import des autres ; le résultat indique les tunnels importés et les échecs.
- Seules ces clés sont acceptées (casse et espaces autour de `=` ignorés) :
  - `[Interface]` : `PrivateKey`, `Address`, `DNS`, `MTU`, `ListenPort`, `Table`
  - `[Peer]` : `PublicKey`, `PresharedKey`, `AllowedIPs`, `Endpoint`, `PersistentKeepalive`
- Toute autre clé ou section est refusée, notamment `PostUp`, `PreUp`, `PostDown`, `PreDown` et `SaveConfig`. Raison : `wg-quick` exécute ces commandes en root ; une configuration modifiée pourrait donc lancer n'importe quoi avec les droits administrateur. La liste blanche est revérifiée par l'assistant à chaque activation et désactivation.
- Les valeurs sont vérifiées aussi, par l'app puis par l'assistant :
  - les caractères de contrôle sont refusés (tous sauf la tabulation, et un CR en fin de ligne pour les fichiers CRLF) ;
  - `*`, `?`, `(` et `)` sont refusés dans toutes les valeurs, et `[` partout sauf dans `Endpoint` (un endpoint IPv6 s'écrit `[adresse]:port`) : `wg-quick` découpe certaines valeurs sans guillemets, le shell les développerait ;
  - dans `Address`, `DNS` et `AllowedIPs`, un mot (séparé par des virgules ou des blancs) qui commence par `-` est refusé : il deviendrait une option de `ifconfig`, `route` ou `networksetup` ;
  - un fichier qui commence par une marque d'ordre des octets UTF-8 (BOM) est refusé : enregistre-le en UTF-8 sans BOM.
- `wg-quick` ne lit jamais le fichier lui-même. À chaque activation et désactivation, l'assistant lui donne une copie canonique construite à partir de ce que la liste blanche a accepté : les sections `[Interface]` et `[Peer]` et des lignes `Clé = valeur` avec l'écriture habituelle de chaque clé, sans commentaires ni lignes vides. La copie est dans un dossier lisible par root seul, supprimé ensuite.
- Si la configuration d'un tunnel actif est modifiée à la main et ne passe plus, sa désactivation est refusée aussi (`wg-quick` l'exécuterait) : le message le dit et nomme la ligne fautive.

### Modifier, exporter, supprimer

« Gérer les tunnels… » ouvre une fenêtre (la même si elle est déjà ouverte) avec un tableau des tunnels : nom, état (`● actif` / `○ inactif`), adresse et, pour un tunnel actif, le trafic `↓ reçu ↑ envoyé`. Tant que la fenêtre est ouverte et visible, l'état et le trafic sont rafraîchis toutes les 2 secondes (`helper status`, sans mot de passe) ; le rafraîchissement s'arrête à la fermeture. La fenêtre n'affiche ni ne lit aucune clé : elle se remplit comme le menu, sans exporter de configuration. Un double-clic sur une ligne (ou la touche Retour) active ou désactive ce tunnel, exactement comme son élément du menu, avec les mêmes contrôles de conflits et avertissements ; avec plusieurs lignes sélectionnées, il ne fait rien.

On peut sélectionner plusieurs tunnels (⌘ ou ⇧ clic). Boutons : « Importer… » (même import que le menu), « Modifier… » (un seul tunnel), « Exporter… » (un seul tunnel) et « Supprimer… » (un ou plusieurs). Chaque action, sauf l'import qui a ses propres règles, demande le mot de passe administrateur, car `/etc/wireguard` n'est lisible que par root, ou ton empreinte si Touch ID est activé (voir « Touch ID »). « Modifier… » et « Supprimer… » sont grisés dès qu'un tunnel actif est sélectionné (« Désactive le tunnel pour le modifier ») : désactive-le d'abord. « Exporter… » marche aussi pour un tunnel actif.

- **Modifier…** : ouvre une fenêtre avec le nom du tunnel et sa configuration en texte (police à chasse fixe, sans correction automatique ni guillemets typographiques, qui abîmeraient les clés). Le nom et la configuration sont vérifiés pendant la saisie (mêmes règles et même liste blanche qu'à l'import ; un nom déjà pris, casse ignorée, est refusé) et « Enregistrer » reste grisé tant qu'il y a une erreur. Renommage et nouveau contenu passent par un seul mot de passe, et le contenu suit le même chemin qu'à l'import (fichier privé, jamais en ligne de commande) ; le contenu n'est remplacé que si le renommage a réussi. En cas d'échec, la fenêtre reste ouverte avec le message. Le texte n'est ni journalisé ni écrit sur le disque, et il est effacé à la fermeture de la fenêtre.
- **Exporter…** : enregistre la configuration complète, **clé privée comprise**, dans le fichier de ton choix (`NOM.conf` par défaut), lisible par toi seul (permissions 600). Garde ce fichier en lieu sûr.
- **Supprimer…** : après une seule confirmation listant les tunnels choisis, efface définitivement leurs configurations, avec un seul mot de passe ou une seule empreinte pour tout le lot (64 tunnels au maximum). Un échec n'arrête pas les autres suppressions ; un message donne le nombre de tunnels supprimés et la raison de chaque échec. Pour garder une configuration, exporte-la d'abord.

### Dossier des configurations

`/etc/wireguard` est lisible uniquement par root : le Finder ne peut pas l'afficher. « Ouvrir le dossier des configs » explique cela et propose d'ouvrir `/etc` ; pour ajouter un tunnel, utilise l'import.

### Quitter

Chaque tunnel actif tourne seul, dans un processus root, indépendant de l'app. Quand des tunnels sont actifs, « Quitter » demande d'abord :

- « Désactiver et quitter » désactive tous les tunnels actifs (sans mot de passe), vérifie de nouveau l'état, puis quitte. Si un tunnel est toujours actif (désactivation impossible, pas de réponse en 30 secondes, ou tunnel activé entre-temps), l'app reste ouverte et indique lequel et pourquoi.
- « Laisser actifs et quitter » quitte en laissant les tunnels connectés.
- « Annuler » garde l'app ouverte.

Sauf si tu choisis de les désactiver, les tunnels restent actifs après la fermeture de WG-Multi. Un redémarrage du Mac les désactive tous. Quand tu rouvres WG-Multi, il affiche les tunnels toujours actifs, et tu peux les désactiver depuis le menu. Seul « Quitter » dans le menu pose la question. La fermeture de session, l'extinction et le redémarrage de l'app après une mise à jour ne demandent jamais rien : pendant une mise à jour, les tunnels restent connectés.

« Quitter », et le redémarrage après une mise à jour, attendent d'abord la fin d'une activation ou d'une désactivation en cours (une minute au plus ; au-delà, tu choisis de quitter quand même ou non) : l'app ne s'arrête jamais sous un `wg-quick` qu'elle a lancé. L'élément de mise à jour du menu est grisé pendant ce temps.

## Touch ID

Touch ID peut remplacer le mot de passe administrateur pour les actions sur les configurations.

- **Activer** : « Activer Touch ID… » dans le menu. L'assistant doit être installé et à jour (sinon, utilise d'abord « Installer l'assistant… » ou « Mettre à jour l'assistant… »), et le Mac doit avoir Touch ID avec au moins une empreinte enregistrée. L'app crée une clé dans la Secure Enclave du Mac, utilisable seulement après une lecture d'empreinte, puis enregistre sa clé publique dans l'assistant ; cet enregistrement demande une fois le mot de passe administrateur. La clé publique est écrite dans le script administrateur lui-même, jamais dans un fichier temporaire qu'un autre programme pourrait échanger pendant que la fenêtre du mot de passe est ouverte. Juste après, l'app demande à l'assistant quelle clé il détient (`helper keyid`, voir plus bas) et vérifie que c'est la sienne. Le menu affiche ensuite « Touch ID : activé ».
- **Ce qui est protégé** : importer des configurations (fichiers, ZIP ou app WireGuard officielle), exporter, ouvrir dans l'éditeur, enregistrer une modification et supprimer des tunnels demandent ton empreinte au lieu du mot de passe. Une seule empreinte suffit par action, même pour un import ou une suppression de plusieurs tunnels, ou un renommage avec nouveau contenu ; chaque action demande sa propre empreinte, même juste après un déverrouillage du Mac par Touch ID. Activer et désactiver un tunnel n'ont jamais demandé de mot de passe et n'en demandent toujours pas.
- **Repli sur le mot de passe** : si tu annules la demande d'empreinte, l'action est abandonnée sans rien modifier. Si Touch ID est indisponible (verrouillé après trop d'essais, capteur absent ou Mac fermé) ou si une autre erreur empêche la signature, l'app l'explique, sans désactiver Touch ID, et propose « Utiliser le mot de passe » ou « Annuler ». Si la demande d'empreinte propose « Utiliser le mot de passe », ce bouton mène directement au mot de passe administrateur.
- **Vérification de la clé** : avant chaque action, et avant de demander ton empreinte, l'app demande à l'assistant l'empreinte de la clé qu'il détient (`helper keyid` : le SHA-256 de la clé publique, sans mot de passe) et la compare à celle de sa propre clé. Si elles diffèrent, rien n'est signé et l'app avertit : « La clé Touch ID enregistrée dans l'assistant n'est pas celle de WG-Multi. Désactive puis réactive Touch ID. » Cela signifie qu'une autre clé que celle de l'app a été enregistrée dans l'assistant (par un autre programme, ou par un enregistrement resté d'avant) : désactive Touch ID (ce qui efface cette clé, mot de passe administrateur), puis réactive-le. L'app ne réenregistre jamais une clé d'elle-même. La même vérification suit une signature refusée : si la clé est toujours celle de l'app, le refus est signalé comme une anomalie et la clé est conservée.
- **Empreintes modifiées** : ajouter ou supprimer une empreinte rend la clé inutilisable (protection voulue : une empreinte ajoutée plus tard ne donne pas accès aux actions). L'app le détecte en comparant l'état des empreintes enregistré à l'activation avec l'état actuel ; elle le signale, désactive Touch ID et passe au mot de passe si tu le choisis ; réactive Touch ID avec « Activer Touch ID… ». De même si l'assistant n'a plus de clé enregistrée. Une signature refusée ou un défi expiré ne désactive jamais Touch ID à lui seul.
- **Désactiver** : « Désactiver Touch ID » efface la clé publique de l'assistant (mot de passe administrateur), puis la clé de l'app.
- **Installer ou mettre à jour l'assistant** demande toujours le mot de passe administrateur. L'activation de Touch ID survit aux mises à jour de l'assistant : la clé publique est gardée dans `/etc/wireguard`, pas dans le dossier de l'assistant.
- La clé de l'app est gardée chiffrée dans `~/Library/Application Support/WG-Multi/touchid.key` (lisible par toi seul) ; elle ne sert que sur la Secure Enclave de ce Mac. L'état des empreintes enregistré à l'activation (non secret) est dans `touchid.state`, à côté.

## Règles de conflit

Vérifiées à l'activation d'un tunnel, par rapport aux tunnels déjà actifs.

**Bloquant** (le tunnel n'est pas activé) :

- un second tunnel avec `DNS` (compte même avec `Table = off`) ;
- une seconde route par défaut dans la même famille : `0.0.0.0/0` pour IPv4, `::/0` pour IPv6, dans les `AllowedIPs` d'un pair.

**Avertissement** (tu peux activer quand même) :

- `AllowedIPs` qui se chevauchent (routes par défaut exclues) ;
- même adresse d'interface (comparée sans le préfixe) ;
- un tunnel connecté dans l'app WireGuard officielle (détecté avec `scutil --nc list`) ;
- une route par défaut IPv4 d'un côté et IPv6 de l'autre : IPv4 passe par le tunnel qui a la route IPv4, IPv6 par celui qui a la route IPv6.

Avec `Table = off` (en minuscules, comme l'exige `wg-quick`), `wg-quick` n'installe aucune route : les `AllowedIPs` de ce tunnel sont ignorés pour la règle de route par défaut et pour les chevauchements.

## Mises à jour

- L'app interroge GitHub au lancement, puis toutes les 24 h, et propose la nouvelle version dans le menu. Elle n'installe rien sans ton clic.
- Chaque mise à jour est vérifiée avant remplacement : signature Ed25519 de l'archive (clé publique intégrée à l'app), identifiant de bundle `io.github.axolotty.wg-multi`, version identique à la release et plus récente que la version installée, puis `codesign --verify`. En cas d'échec, l'app installée n'est pas touchée.
- Les téléchargements viennent uniquement de `github.com/axolotty/wg-multi`. La seule donnée envoyée est la requête elle-même, avec l'en-tête `User-Agent: WG-Multi`.
- L'app doit pouvoir écrire dans son dossier (d'où `/Applications`).

## Désinstallation

1. Désactive tous les tunnels depuis le menu (aucun `●`), décoche « Lancer au démarrage » si besoin, puis « Quitter ».
2. Supprime l'assistant, ses outils et la règle sudoers (mot de passe administrateur) :

   ```
   sudo rm -rf /usr/local/libexec/wg-multi
   sudo rm -f /etc/sudoers.d/wg-multi
   ```

3. Si Touch ID était activé, supprime aussi sa clé publique et la clé de l'app :

   ```
   sudo rm -rf /etc/wireguard/.touchid.pem /etc/wireguard/.touchid-state
   rm -f ~/Library/Application\ Support/WG-Multi/touchid.key ~/Library/Application\ Support/WG-Multi/touchid.state
   ```

4. Supprime l'app :

   ```
   sudo rm -rf /Applications/WG-Multi.app
   ```

5. Facultatif, **attention** : `/etc/wireguard` contient tes configurations, clés privées comprises, et sert aussi à `wg-quick` utilisé sans l'app. Ne le supprime que si tu n'en as plus besoin ou que tu en as une copie :

   ```
   sudo rm -rf /etc/wireguard
   ```

## Sécurité

- Les outils sont copiés dans `/usr/local/libexec/wg-multi/` en root:wheel, parce que `wg-quick` s'exécute en root : il ne doit pas utiliser des fichiers modifiables par l'utilisateur (comme un Homebrew installé sous ton compte).
- Avant toute action, l'assistant vérifie que lui-même, `bin/` et son contenu, `/etc/wireguard` et tous leurs dossiers parents appartiennent à root et ne sont modifiables ni par le groupe ni par les autres. Sinon il s'arrête (code de sortie 3) et le menu propose de réinstaller. Il lance les outils avec un environnement vide, sauf `PATH`.
- Les noms de tunnel sont validés (code de sortie 2 sinon) et les configurations passent par la liste blanche ci-dessus.
- Touch ID : `import`, `export`, `replace`, `rename` et `delete` demandent le mot de passe administrateur, ou une signature Touch ID. L'enrôlement (`helper enroll`, mot de passe administrateur) enregistre la clé publique P-256 de l'app (clé privée dans la Secure Enclave, utilisable seulement avec ton empreinte) dans `/etc/wireguard/.touchid.pem` (root, 600) ; `helper unenroll` l'efface, avec le dossier `.touchid-state`. L'enrôlement met le PEM en ligne dans le script administrateur, après un contrôle strict (armure et lignes base64 seulement) : aucun fichier n'est lu pendant que la fenêtre du mot de passe est ouverte. `helper keyid` (sans mot de passe) affiche le SHA-256 de la clé publique enregistrée sous forme DER (SubjectPublicKeyInfo), ou `none` ; l'app le compare au SHA-256 du DER de sa propre clé après l'enrôlement et avant chaque action, si bien qu'une clé enregistrée par quelqu'un d'autre n'est jamais utilisée. Pour une action, l'app obtient de `helper challenge` un nonce aléatoire (32 octets, à usage unique, valable 60 secondes), signe la commande, ses arguments, le nonce et l'empreinte SHA-256 du contenu, puis appelle `helper signed COMMANDE ARGS…`. Chaque nonce a son propre fichier dans `/etc/wireguard/.touchid-state` (root, 700), nommé d'après le nonce ; 16 au plus sont en attente (quelques-uns de plus un instant quand des défis arrivent en même temps ; le suivant en retire), et un nouveau défi supprime ceux qui ont expiré, puis les plus anciens : une rafale de défis ne peut ni bloquer un nouveau défi ni user la clé de l'app. Un processus local qui demande des défis sans arrêt peut toutefois supprimer le nonce de l'app avant qu'il serve, et faire ainsi échouer les actions par Touch ID (l'app réessaie une fois) ; le mot de passe administrateur fonctionne toujours. Le nonce puis la signature passent sur l'entrée standard, en deux premières lignes avant le contenu, jamais sur la ligne de commande (visible de tous avec `ps`). L'assistant consomme le nonce qui y est nommé avant tout autre contrôle, de façon atomique, garde l'entrée dans ce dossier privé, vérifie la signature avec `/usr/bin/openssl` et n'exécute la commande qu'ensuite, avec les mêmes vérifications que par mot de passe. Une signature fausse, d'une autre clé, ou portant sur une autre commande, d'autres arguments ou un autre contenu est refusée sans rien modifier (« signature refusée ») ; un nonce inconnu, déjà utilisé ou expiré a son propre message (« défi inconnu ou expiré »), après quoi l'app redemande un nonce une fois, sans nouvelle empreinte. `enroll` et `unenroll` restent hors de la règle sudoers. Touch ID protège contre un autre utilisateur ou une action sans empreinte, pas contre un logiciel malveillant déjà lancé sous ta session : un tel logiciel pourrait utiliser la clé de l'app en affichant sa propre demande d'empreinte.

Ce que WG-Multi ne protège pas : un programme déjà exécuté sous ton compte peut modifier `WG-Multi.app` lui-même (dans `/Applications` par exemple), y compris l'assistant et les outils qu'elle contient. Une réinstallation de l'assistant copie en root ce que contient l'app à ce moment-là : la confiance repose sur l'app que tu as téléchargée et sur le dossier où elle est installée.

## Alternative en terminal

Sans l'app :

```
brew install wireguard-tools
sudo wg-quick up <fichier.conf>
```

`wg-quick` peut aussi activer plusieurs tunnels à la fois. L'app WireGuard officielle, elle, n'en active qu'un seul à la fois.

## Compiler depuis les sources

Prérequis : macOS arm64, Command Line Tools ou Xcode avec Swift 6 ou plus, et Go 1.23.1 ou plus pour compiler wireguard-go.

```
swift test
bash Tests/helper/test-helper.sh        # idem pour les autres Tests/helper/*.sh
scripts/build-app.sh X.Y.Z
```

`scripts/build-app.sh` compile les outils depuis les sources épinglées dans `scripts/tools.lock` (vérifiées par sha256 ou par commit), puis produit `build/WG-Multi.app` et `build/WG-Multi-X.Y.Z.zip`. Sans Go, `scripts/build-app.sh X.Y.Z --incomplete` construit l'app sans wireguard-go, pour un usage local : aucun zip n'est produit et l'assistant ne peut pas être installé.

## Logiciels tiers inclus

| Logiciel | Version | Licence |
| --- | --- | --- |
| bash | 5.3 + 20 patchs officiels (001 à 020) | GPL v3 ou ultérieure |
| wireguard-tools : `wg-quick` | v1.0.20260223 | GPL-2.0 |
| wireguard-tools : `wg` | v1.0.20260223 | GPL-2.0 OR MIT |
| wireguard-go | 0.0.20250522 | MIT |
| Bibliothèque standard et runtime Go, intégrés à `wireguard-go` | chaîne Go de la compilation (indiquée dans `SOURCES.txt`) | BSD-3-Clause |
| `golang.org/x/crypto`, intégré à `wireguard-go` | v0.37.0 | BSD-3-Clause |
| `golang.org/x/net`, intégré à `wireguard-go` | v0.39.0 | BSD-3-Clause |
| `golang.org/x/sys`, intégré à `wireguard-go` | v0.32.0 | BSD-3-Clause |

Les textes de licence sont dans [`Resources/licenses/`](Resources/licenses) et dans l'app. Les licences Go sont rassemblées à la compilation par `scripts/build-tools.sh` : celle de la chaîne Go, et celles des modules listés dans les informations de compilation du binaire `wireguard-go` (`go version -m`), exactement ceux qui y sont liés ; la compilation échoue s'il en manque une. Dans l'app, ce sont `licenses/go-LICENSE` et `licenses/go-module-*-LICENSE`, et `licenses/SOURCES.txt` donne la version de chaque module. Les sources de bash (avec ses patchs) et de wireguard-tools sont jointes à chaque release.

## Marques et licence

"WireGuard" et le logo "WireGuard" sont des marques déposées de Jason A. Donenfeld.

WG-Multi n'est pas affilié à WireGuard ni à Jason A. Donenfeld, et n'est pas approuvé par eux.

WG-Multi est distribué sous licence MIT : voir [LICENSE](LICENSE).
