# Optional Google account linking

**Get started** opens the local studio without an account. Google is only contacted when you explicitly sign in. Signing in sets a display profile on this device. It does not sync, isolate or back up recordings, voices, images or models.

Choose **Sign in with Google** on the welcome screen or in Settings. The Resona build includes its public iOS OAuth client ID and registered return scheme. No Firebase file is needed on the phone.

## Configure your own fork

1. In [Google Auth Platform](https://console.cloud.google.com/auth/clients), use a project you control. Configure branding, audience and test users if the app is in testing.
2. Create an **iOS** OAuth client with the bundle identifier used by your signed application. The Xcode target uses `org.resona.studio.ios`. Check your signing tool for changes before registering it.
3. In `Resources/Info.plist`, replace `ResonaGoogleIOSClient` with your public iOS client ID and the Google entry under `CFBundleURLTypes → CFBundleURLSchemes` with its reversed client ID. Update the URL type name for your bundle. Never commit the Firebase configuration file, API key or a client secret.
4. Rebuild and test successful sign-in, cancellation, denial and sign-out on the signed target before distribution. A bundled ID takes precedence over any local setting.

## Implementation

The system web authentication session handles a reverse-client-ID callback with the path `/oauth2redirect`. The app uses authorization code flow, state and PKCE S256, followed by Google's userinfo endpoint. The access token is transient. Only the name and verified email are retained as a protected local display profile excluded from backups. No Google credential is saved. This profile is not an authorization boundary for local data.

Signing out removes the profile and reopens the welcome screen. It does not delete media, revoke account permissions, or sign you out of other Google apps. Manage grants in [Google Account connections](https://myaccount.google.com/connections).

[Google native OAuth guidance](https://developers.google.com/identity/protocols/oauth2/native-app) · [Apple AuthenticationServices](https://developer.apple.com/documentation/authenticationservices/webauthenticationsession)
