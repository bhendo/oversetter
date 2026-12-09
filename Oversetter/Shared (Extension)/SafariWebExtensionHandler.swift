//
//  SafariWebExtensionHandler.swift
//  Shared (Extension)
//
//  Receives batches from background.js (browser.runtime.sendNativeMessage) and
//  translates them on-device with Translator.
//
//  Request:  { type: "translate", units: [[String]] }   one array of runs per block
//  Response: { translations: [[String]] }  or  { error: String }
//

import Foundation
import SafariServices

class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {

    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message = item?.userInfo?[SFExtensionMessageKey] as? [String: Any]
        let type = message?["type"] as? String
        let units = message?["units"] as? [[String]] ?? []

        Task {
            let reply: [String: Any]
            switch type {
            case "translate":
                switch await Translator.shared.translate(units) {
                case .success(let translations): reply = ["translations": translations]
                case .failure(let failure): reply = ["error": failure.message]
                }
            default:
                reply = ["error": "Unknown message type: \(type ?? "none")"]
            }
            let response = NSExtensionItem()
            response.userInfo = [SFExtensionMessageKey: reply]
            context.completeRequest(returningItems: [response], completionHandler: nil)
        }
    }
}
