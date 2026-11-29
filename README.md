# Relevé HTA — By EL HANSALI AHMED

## Préparation
1. Installer Flutter stable et Android SDK.
2. Dans `lib/main.dart`, remplacer `'<ID_FICHIER_UTILISATEURS>'` par l'ID réel du fichier Google Drive des utilisateurs.
3. Le fichier utilisateurs doit avoir les colonnes `Nom`, `Matricule`, `Mot de passe`. Pour une sécurité réelle, privilégier un service d'authentification côté serveur : une feuille Google Drive contenant des mots de passe n'est pas un stockage sûr.
4. Lancer `chmod +x build_apk.sh && ./build_apk.sh`.

L'APK sera généré dans `build/app/outputs/flutter-apk/app-release.apk`.

## Remarques à valider
- Google Drive peut refuser le téléchargement direct si le fichier n'est pas partagé en lecture avec toute personne disposant du lien. Pour Google Sheets, l'URL gviz peut être nécessaire.
- Le champ mot de passe accepte actuellement le mot de passe en clair ou son SHA-256. Le hachage côté client ne remplace pas une authentification sécurisée.
- `shared_preferences` est pratique pour un petit volume, mais ne convient pas à une très grande liste de clients.
- L'export utilise le paquet `excel` pour produire un vrai XLSX. Sur Android, le sélecteur de sauvegarde dépend du fournisseur de documents installé.
- La saisie est sauvegardée automatiquement. La validation finale est conservée dans la date de lecture.
