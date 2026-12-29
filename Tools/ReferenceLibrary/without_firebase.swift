// Lets the Mac tools build the app's own code without the Firebase packages.
@MainActor func FirebaseAccounts() -> AccountService? { nil }
@MainActor func FirebaseSharing() -> SharingService? { nil }
