//
//  ExtensionCommunicationHelper.swift
//  Code
//
//  Created by Ken Chung on 29/04/2024.
//

import Foundation

class ExtensionCommunicationHelper {
    /// Shared by the app and its extension. Set in Signing.xcconfig.
    static let appGroupIdentifier =
        Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as! String

    static let containerURL = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: appGroupIdentifier)
}
