import Foundation

let args = CommandLine.arguments
if args.count > 2, args[1] == "--scan" { exit(SelfTest.scan(args[2])) }
if args.count > 2, args[1] == "--tempo" { exit(SelfTest.tempo(args[2])) }
if args.count > 2, args[1] == "--joins" { exit(SelfTest.joins(args[2])) }
if args.count > 2, args[1] == "--groove" { exit(SelfTest.groove(args[2])) }
if args.count > 2, args[1] == "--selftest" { exit(SelfTest.run(args[2])) }
RefrainApp.main()
