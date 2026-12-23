// SPDX-License-Identifier: GPL-3.0-only
import Foundation

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let week = output.appendingPathComponent("WeekBackgrounds")
try FileManager.default.createDirectory(at: week, withIntermediateDirectories: true)
try renderBackgrounds(in: week)
try renderBrand(in: output)
