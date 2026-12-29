# Password rules: what to set in Firebase

**Set and live since December 29, 2026.** Still to check: the reset page, step 1 under "Check it". Use a test account.

The app checks these before "Make an account" or "Change password" turns on. Firebase has to check them too, because the reset link in the email opens a web page that never goes through the app.

| Rule | In the app | In Firebase |
| --- | --- | --- |
| 8 characters or more | `Password.shortest` | Minimum password length: 8 |
| 1 uppercase letter | A to Z | Uppercase character required: on |
| 1 special character | `Password.special` | Non-alphanumeric character required: on |

**These don't go in Firestore.** Firebase Authentication keeps the passwords and checks them itself. Never save a password, or its strength, in a Firestore document. `firestore.rules` doesn't change.

## How it was set up

1. Open the [Firebase console](https://console.firebase.google.com/project/poser-d7d98/authentication/settings), then Authentication > Settings > Password policy.
2. Set the three rules above. Leave lowercase and number **off**, or people will be turned away for something the app never asked for.
3. Choose **Require**, not Notify. Notify lets weak passwords through.
4. Leave **force upgrade on sign-in off**. The app has no screen for it, so anyone with an older password would be locked out until they reset it.
5. Save.

## Check it

1. On the reset page from a "Forgot password?" email, try `lattes12`. It should be refused.
2. Try `Lattes!!`. It should work, and so should logging in with it.
3. Log in with an account made before the rules. It should still work.

## Already done in the app

- The strength bars and the rules: `Password` in `Poser/Account.swift` and `PasswordMeter` in `Poser/AccountView.swift`.
- When Firebase refuses a password for breaking the policy, the app says "Choose a stronger password." instead of "Something went wrong." (`FirebaseAccounts.translate`).

## If a rule changes

Change `Password` in the app and the policy in Firebase together. Firebase only counts these as special, so `+`, `=` and spaces don't:

```
^ $ * . [ ] { } ( ) ? " ! @ # % & / \ , > < ' : ; | _ ~ ` -
```

"Strong" (12 characters or more, and not built on a common word) is only a nudge in the app. Firebase can't check that and doesn't need to.

From Firebase's [password policy docs](https://docs.cloud.google.com/identity-platform/docs/password-policy).
