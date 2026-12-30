//
//  EraseAllSettings.swift
//  Code
//

import Foundation

/// Also erases the passwords and private keys of git and of all remotes.
///
/// - Returns: Whether the keychain is empty now.
func eraseAllSettings() -> Bool {
    UserDefaults.standard.dictionaryRepresentation().keys.forEach { key in
        UserDefaults.standard.removeObject(forKey: key)
    }
    NSUserActivity.deleteAllSavedUserActivities {}

    // Fails if there is nothing to remove
    _ = KeychainWrapper.standard.removeAllKeys()
    return KeychainWrapper.standard.allKeys().isEmpty
}
