//
//  ActionRequestHandler.swift
//  extension
//
//  Created by Ken Chung on 22/2/2021.
//

import CoreServices
import SwiftWS

func installNotificationObserver(){
    let notificationName = "com.thebaselab.code.node.stop" as CFString
    let notificationCenter = CFNotificationCenterGetDarwinNotifyCenter()
    
    CFNotificationCenterAddObserver(notificationCenter, nil,
                                    { (
                                        center: CFNotificationCenter?,
                                        observer: UnsafeMutableRawPointer?,
                                        name: CFNotificationName?,
                                        object: UnsafeRawPointer?,
                                        userInfo: CFDictionary?
                                    ) in
                                        exit(0)
                                    },
                                    notificationName,
                                    nil,
                                    CFNotificationSuspensionBehavior.deliverImmediately)
}


class BinaryExecutor {
    let listener = OutputListener()
    let frameAdaptor = LSPFrameAdaptor()
    var needFrameAdaptor: Bool = false
    
    let constants = [
        "${JAVA_LSP_FAT_JAR_PATH}": Resources.javaLSP
    ]
    
    func writeToStdin(data: String){
        if needFrameAdaptor {
            frameAdaptor.receiveWebSocket(data: data)
        }else {
            listener.write(text: data)
        }
    }
    
    func executeBinary(
        args: [String],
        workingDirectory: URL,
        sharedFrameworksDirectory: URL,
        pythonLibraryDirectory: URL?,
        redirectStderr: Bool,
        ws: SwiftWS.WebSocket,
        isLanguageService: Bool,
        environment: [String: String],
        onFinish: @escaping () -> Void
    ){
        atexit {
            // Allow stdout to properly print before exit
            fflush(stdout)
            usleep(200000) // 0.2 seconds
        }
        
        var args = args
        args = args.map {
            if let replacement = constants[$0] {
                return replacement
            }else {
                return $0
            }
        }
        
        guard let executable = args.first else {
            return
        }
        
        self.needFrameAdaptor = isLanguageService
        
        // `ws.send` only appends to a queue. Calling it directly keeps the output in order.
        frameAdaptor.onSendToWebSocket = { data in
            ws.send(data)
        }
        frameAdaptor.onWriteToStdin = { [weak self] data in
            self?.listener.write(text: data)
        }
        
        DispatchQueue.main.sync {
            FileManager.default.changeCurrentDirectoryPath(workingDirectory.path)
            
            self.listener.openConsolePipe()
            self.listener.onStdout = { text in
                if self.needFrameAdaptor {
                    self.frameAdaptor.receiveStdout(data: text)
                }else {
                    ws.send(text)
                }
            }
            if !redirectStderr { return }
            self.listener.onStderr = { text in
                ws.send(text)
            }
        }
        
        DispatchQueue.global(qos: isLanguageService ? .utility : .default).async {
            var exitCode: Int32 = 0
            switch executable {
            case "java", "javac":
                JavaLauncher.shared.launchJava(args: args, frameworkDirectory: sharedFrameworksDirectory, currentDirectory: workingDirectory)
            case "node":
                exitCode = NodeLauncher.shared.launchNode(args: args, environment: environment)
            default:
                SystemCommandLauncher.shared.launchSystemCommand(args: args, pythonLibraryDirectoryURL: pythonLibraryDirectory)
            }
            onFinish()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                self.listener.closeConsolePipe()
                ws.close(code: ExtensionServiceReply.closeCode(forExitCode: exitCode), reason: "finished")
            }
        }
    }
}

class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    
    var wss: SwiftWS? = nil
    let queue = DispatchQueue(label: "extension.wss")
    /// The one request this process runs. Only accessed on the server's event loop.
    private var running: (connection: SwiftWS.WebSocket, isLanguageService: Bool)? = nil
    private let exitingLock = NSLock()
    private var _isExiting = false
    /// The process exits after its request and the app launches a new one, which can take new requests.
    private var isExiting: Bool {
        get { exitingLock.withLock { _isExiting } }
        set { exitingLock.withLock { _isExiting = newValue } }
    }
    
    func beginRequest(with context: NSExtensionContext) {
        installNotificationObserver()
        
        guard wss == nil else {
            context.cancelRequest(withError: AppExtensionError.serverAlreadyStarted)
            return
        }
        
        var isStale = false
        guard let item = context.inputItems.first as? NSExtensionItem,
              let serverPort = item.userInfo?["port"] as? Int,
              let frameworkDirectoryBookmarkData = item.userInfo?["frameworksDirectoryBookmark"] as? Data,
              let frameworkDirectoryURL = try? URL(resolvingBookmarkData: frameworkDirectoryBookmarkData, bookmarkDataIsStale: &isStale)
        else {
            context.cancelRequest(withError: AppExtensionError.missingServerConfiguration)
            return
        }
        let pythonLibraryDirectoryBookmarkData = item.userInfo?["pythonLibraryDirectoryBookmark"] as? Data
        var pythonLibraryDirectoryURL: URL? = nil
        if let pythonLibraryDirectoryBookmarkData {
            pythonLibraryDirectoryURL = try? URL(resolvingBookmarkData: pythonLibraryDirectoryBookmarkData, bookmarkDataIsStale: &isStale)
        }
        
        _ = frameworkDirectoryURL.startAccessingSecurityScopedResource()
        _ = pythonLibraryDirectoryURL?.startAccessingSecurityScopedResource()
        
        let wss = SwiftWS(port: serverPort, queue: queue)
        self.wss = wss
        
        let binaryExecutor = BinaryExecutor()
        
        wss.onConnection { ws, head in
            if self.isExiting {
                ws.close(code: ExtensionServiceReply.restartingCloseCode, reason: "restarting")
                return
            }
            
            var isRejected = false
            
            ws.onMessage { message in
                let ws = message.target
                
                if isRejected { return }
                if self.running?.connection === ws {
                    binaryExecutor.writeToStdin(data: message.data)
                    return
                }
                
                let jsonData = message.data.data(using: .utf8)!
                guard let request: ExecutionRequestFrame = try? JSONDecoder().decode(ExecutionRequestFrame.self, from: jsonData) else {
                    ws.send("malformed message")
                    return
                }
                
                if let running = self.running {
                    isRejected = true
                    if !self.isExiting && !running.isLanguageService {
                        ws.close(code: ExtensionServiceReply.busyCloseCode, reason: "server busy")
                        return
                    }
                    ws.close(code: ExtensionServiceReply.restartingCloseCode, reason: "restarting")
                    if !self.isExiting {
                        // Any request replaces a language server: a command, or another language server when
                        // the editor connects without having closed its previous connection.
                        self.isExiting = true
                        // Leaves time for the close frame to go out
                        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
                            _exit(0)
                        }
                    }
                    return
                }
                
                self.running = (ws, request.isLanguageService)
                
                var workingDirectoryUrl: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                
                if let workingDirectoryBookmark = request.workingDirectoryBookmark,
                   let workingDirectoryURL = try? URL(resolvingBookmarkData: workingDirectoryBookmark, bookmarkDataIsStale: &isStale){
                    _ = workingDirectoryURL.startAccessingSecurityScopedResource()
                    workingDirectoryUrl = workingDirectoryURL
                }
                
                let execute = {
                    binaryExecutor.executeBinary(args: request.args, workingDirectory: workingDirectoryUrl, sharedFrameworksDirectory: frameworkDirectoryURL,
                                                 pythonLibraryDirectory: pythonLibraryDirectoryURL ,redirectStderr: request.redirectStderr, ws: ws, isLanguageService: request.isLanguageService,
                                                 environment: request.environment ?? [:], onFinish: { self.isExiting = true })
                }
                
                if request.isLanguageService {
                    // The language client only understands JSON-RPC
                    execute()
                } else {
                    // The app repeats a request that was not accepted, so the command must not start before this is sent
                    ws.send(ExtensionServiceReply.accepted) { error in
                        if error == nil { execute() }
                    }
                }
            }
            
            ws.onClose { event in
                // Rejected connections must not end the running request
                guard event.target === self.running?.connection else { return }
                // Not `wss.close()`, which crashes when called on the event loop. `_exit` skips the exit
                // handlers and destructors, which must not run while a command is still using them.
                _exit(0)
            }
        }
    }
}
