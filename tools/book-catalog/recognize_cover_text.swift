import Foundation
import Vision
import AppKit
let folder=URL(fileURLWithPath:CommandLine.arguments[1])
let fm=FileManager.default
let dirs=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).filter{$0.lastPathComponent.hasPrefix("se-")}.sorted{$0.path<$1.path}
var output:[[String:Any]]=[]
for dir in dirs {
 let file=dir.appendingPathComponent("generation.json")
 guard let data=try? Data(contentsOf:file),let job=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],job["status"] as? String=="generated",let source=job["source_png"] as? String else{continue}
 let req=VNRecognizeTextRequest();req.recognitionLevel = .accurate;req.usesLanguageCorrection=false;req.recognitionLanguages=["en-US"]
 do{try VNImageRequestHandler(url:URL(fileURLWithPath:source),options:[:]).perform([req]);let lines=(req.results ?? []).compactMap{$0.topCandidates(1).first?.string};output.append(["id":dir.lastPathComponent,"lines":lines])}
 catch{output.append(["id":dir.lastPathComponent,"error":String(describing:error)])}
}
let result=try JSONSerialization.data(withJSONObject:output,options:[.prettyPrinted,.sortedKeys]);try result.write(to:folder.appendingPathComponent("ocr.json"))
print("Recognized \(output.count) covers")
