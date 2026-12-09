//
//  ViewController.swift
//  Shared (App)
//
//  The storyboards instantiate this controller. Its whole UI is SetupView, so
//  loadView builds a hosting view instead of loading the storyboard's view.
//

import SwiftUI

#if os(iOS)
    import UIKit

    class ViewController: UIViewController {
        override func loadView() {
            let host = UIHostingController(rootView: SetupView())
            addChild(host)
            let root = UIView()
            host.view.frame = root.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            root.addSubview(host.view)
            view = root
            host.didMove(toParent: self)
        }
    }

#elseif os(macOS)
    import Cocoa

    class ViewController: NSViewController {
        override func loadView() {
            view = NSHostingView(rootView: SetupView())
        }
    }
#endif
