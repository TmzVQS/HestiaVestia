# Installer HestiaVestia

## 1. Le Mac

Télécharge [HestiaVestia-mac.zip](https://github.com/TmzVQS/HestiaVestia/releases/latest/download/HestiaVestia-mac.zip), ouvre-le, puis glisse `HestiaVestia.app` dans Applications. Au premier lancement, macOS peut refuser : va dans Réglages Système › Confidentialité et sécurité › « Ouvrir quand même ».

Ensuite, HestiaVestia se met à jour seule : elle te prévient, et tu acceptes.

## 2. Le serveur

Home Assistant doit rester allumé en permanence : c'est lui qui lance les scénarios.

**Sur ce Mac** (puce Apple, 8 Go de mémoire, 20 Go libres ; 40 de préférence, car le serveur peut grandir jusqu'à 32 Go) : dans HestiaVestia, clique sur « Créer le serveur sur ce Mac », puis « Commencer ». HestiaVestia installe UTM, télécharge Home Assistant, crée la machine virtuelle et la démarre. Quand macOS demande si HestiaVestia peut contrôler UTM, réponds **Autoriser**. Compte 10 à 30 minutes. À la fin, tu choisis ton identifiant et ton mot de passe.

- Le Mac doit rester allumé, avec la session ouverte. HestiaVestia l'empêche de se mettre en veille, relance le serveur s'il s'arrête et s'ouvre avec la session.
- Fermer le capot d'un portable l'endort : un Mac fixe convient mieux.
- Le Wi-Fi suffit, même avec un VPN actif. Évite seulement les réseaux « invités », qui refusent souvent une machine virtuelle. Si tu branches le Mac en Ethernet plus tard, le serveur suit tout seul.
- Après une coupure de courant, il faut rouvrir la session du Mac.

**Sur un boîtier dédié** : c'est le plus fiable. Voir [les choix possibles](https://www.home-assistant.io/installation/). Branche-le, puis ouvre HestiaVestia : elle le trouve et crée ton compte.

**Tu as déjà Home Assistant** : HestiaVestia le trouve sur le Wi-Fi. Sinon, tape son adresse.

## <a id="iphone"></a>3. L'iPhone

Avec un compte Apple gratuit, une app doit être signée de nouveau tous les 7 jours. [MacWiFiSigner](https://github.com/TmzVQS/MacWiFiSigner) le fait seul, par le Wi-Fi.

**Pour recevoir aussi les nouvelles versions** (il faut Xcode) :

1. Dans le Terminal : `git clone https://github.com/TmzVQS/HestiaVestia.git`
2. Dans MacWiFiSigner, ajoute le projet `HestiaVestia.xcodeproj` avec le schéma **HestiaVestia**.
3. Active l'option « git pull ».

Quand une version sort, ton Mac la récupère, la construit et l'installe.

**Sans Xcode** : ajoute [HestiaVestia.ipa](https://github.com/TmzVQS/HestiaVestia/releases/latest/download/HestiaVestia.ipa) dans MacWiFiSigner. Il renouvelle la signature, mais les nouvelles versions sont à télécharger à la main. HestiaVestia te prévient quand il y en a une.

La première fois, active le mode développeur dans Réglages › Confidentialité et sécurité. Ouvre ensuite HestiaVestia sur le même Wi-Fi que le serveur, touche « Scanner le code », puis affiche le code sur le Mac : Réglages › Connecter un appareil. Ton identifiant et ton mot de passe marchent aussi.

## 4. La mise en route

HestiaVestia affiche ce qu'il reste à faire. Tu peux y revenir par Réglages › Mise en route.

### Placer la maison

Cherche ton adresse ou utilise ta position, puis ajuste la carte.

### Ajouter les appareils

| Appareil | Choix dans HestiaVestia | Avant de commencer |
|---|---|---|
| Mi LED Smart Bulb | Ampoule Mi ou Yeelight | Ajoute l'ampoule dans l'app **Yeelight** et active « Contrôle LAN ». Il te faut son adresse IP. |
| Mi Air Purifier 3H | Purificateur ou ventilateur Xiaomi | Ton compte Xiaomi et sa région. |
| Ventilateur Xiaomi | Le même choix | Son modèle est écrit sur l'étiquette ou dans l'app Xiaomi Home. S'il est refusé, passe par « Tout le compte Xiaomi Home ». |
| Robot S10+ | Robot S10+ avec sa carte | HestiaVestia installe l'extension Dreame Vacuum. |

Les extensions viennent de la Marketplace de Home Assistant (version 2026.11 ou plus récente). Elles sont écrites par d'autres auteurs, et Home Assistant ne contrôle pas leur code : HestiaVestia te le rappelle avant de les installer.

Le mot de passe Xiaomi est envoyé à ton Home Assistant, et HestiaVestia ne le garde pas. Dans ta box, donne une **adresse IP fixe** aux ampoules.

Si le robot n'a pas encore de carte, lance un nettoyage complet. Dans l'onglet Plan, touche ensuite « Placer les appareils » et glisse chaque appareil à sa place.

### Accéder à la maison de l'extérieur

C'est nécessaire pour les départs : une fois hors du Wi-Fi, l'iPhone doit pouvoir joindre le serveur.

1. Dans HestiaVestia, choisis « Installer Tailscale sur le serveur », puis connecte-toi à ton compte Tailscale (gratuit) sur la page qui s'ouvre.
2. Sur le Mac, clique sur « Installer Tailscale sur ce Mac » : HestiaVestia le télécharge, le vérifie et l'ouvre. Il te reste à accepter ce que macOS demande et à te connecter. S'il est déjà là, elle te le dit.
3. Installe [Tailscale](https://tailscale.com/download) sur l'iPhone avec le même compte, et laisse-le actif.
4. Dans ta liste de machines Tailscale, désactive l'expiration de la clé de « homeassistant ».

Tes autres appareils reçoivent l'adresse automatiquement. Un iPhone n'accepte qu'un VPN à la fois : Tailscale ne peut pas tourner en même temps que ProtonVPN, par exemple.

### Arrivées et départs

Sur l'iPhone, active « Arrivées et départs », puis autorise la position sur **Toujours**. Ne ferme pas HestiaVestia en la balayant vers le haut : iOS peut alors cesser de la réveiller. iOS met parfois quelques minutes à remarquer un passage.

## 5. Les mises à jour de Home Assistant

Quand une mise à jour est prête, HestiaVestia l'affiche sur l'accueil. Elle s'installe en un bouton, depuis l'iPhone ou le Mac. Rien ne s'installe sans ton accord, et une sauvegarde est faite avant quand Home Assistant le permet.

## 6. Sauvegarder et changer de serveur

Dans Réglages › Sauvegardes, active « Chaque nuit ». Le serveur garde les sept dernières sauvegardes, et le Mac peut en garder une copie.

**Passer sur un boîtier** : branche-le sur la box, attends qu'il démarre, puis choisis Réglages › Changer de serveur sur le Mac. HestiaVestia copie toute la maison, vérifie que le nouveau serveur répond, puis seulement arrête l'ancien.

**Le serveur est cassé** : installe un serveur neuf. Au premier écran de HestiaVestia, choisis « Restaurer une sauvegarde ».

## 7. Présence dans une pièce

Il faut un capteur de présence par pièce, de préférence à ondes millimétriques (« mmWave »), car il voit aussi une personne immobile. Vérifie qu'il est compatible avec Home Assistant, ajoute-le dans HestiaVestia, range-le dans sa pièce, puis choisis le modèle « Quand j'entre dans une pièce ».

## En cas de souci

- **HestiaVestia ne peut pas piloter UTM** : Réglages Système › Confidentialité et sécurité › Automatisation › HestiaVestia, puis active UTM.
- **Le serveur n'obtient pas d'adresse** : redémarre la box, coupe le VPN s'il y en a un, puis « Réessayer ». HestiaVestia reprend où elle en était.
- **Serveur introuvable** : vérifie que l'appareil est sur le même Wi-Fi et que HestiaVestia a accès au réseau local (Confidentialité et sécurité › Réseau local).
- **Ampoule « indisponible »** : son adresse IP a changé, ou « Contrôle LAN » est désactivé.
- **Le départ n'éteint rien** : coupe le Wi-Fi de l'iPhone et ouvre HestiaVestia. Si elle ne se connecte pas, vérifie que Tailscale est actif.
