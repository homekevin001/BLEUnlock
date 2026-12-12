import Foundation

// The build embeds the exact CodeDirectory hashes of the paired universal app.
// Never load a requirement, path, or command from a user's writable files.
guard geteuid() == 0, getppid() == 1 else { exit(EX_NOPERM) }
let listener = NSXPCListener(machServiceName: powerServiceName)
listener.setConnectionCodeSigningRequirement(pairedClientRequirement)
let server = PowerServer(policy: MacSleepPolicy())
listener.delegate = server
signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler { exit(server.shutDown() ? EXIT_SUCCESS : EXIT_FAILURE) }
termination.resume()
listener.resume()
dispatchMain()
