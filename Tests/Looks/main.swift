import CoreImage
import Foundation
let colors = CIImage(color:CIColor(red:0.4,green:0.7,blue:0.6)).cropped(to:CGRect(x:0,y:0,width:540,height:960))
let context = CIContext()
var renders = 0
for l in Look.allCases {
    for mix in [0.0,0.45,1.0] {
        let x = l.apply(colors,strength:mix)
        precondition(x.extent == colors.extent)
        if mix == 0 { precondition(x === colors) }
        if context.createCGImage(x,from:x.extent) != nil { renders += 1 }
    }
}
for a in Assist.allCases { precondition(a.overlay(colors).extent == colors.extent) }
print(Look.allCases.count*3,"filter graph checks passed, 4 monitoring checks passed, renders", renders)
let sample = """
TITLE "Identity"
LUT_3D_SIZE 2
DOMAIN_MIN 0 0 0
DOMAIN_MAX 1 1 1
0 0 0
1 0 0
0 1 0
1 1 0
0 0 1
1 0 1
0 1 1
1 1 1
"""
let lut = try Cube(data:Data(sample.utf8),title:"Identity")
precondition(lut.dimension == 2 && lut.bytes.count == 128)
precondition(lut.apply(colors,strength:0.5).extent == colors.extent)
for text in ["", "LUT_3D_SIZE 66", sample+"\n0 0 0",sample.replacingOccurrences(of:"1 0 1",with:"NaN 0 1"),sample.replacingOccurrences(of:"MAX 1",with:"MAX 2"),String(sample.dropLast(6))] {
    precondition((try? Cube(data:Data(text.utf8),title:"Bad")) == nil)
}
print("LUT checks passed")
precondition(Set(CollectionName.allCases.flatMap { $0.items }) == Set(Look.allCases))
for pack in CollectionName.allCases {
    precondition(pack.items.first == .clean && Set(pack.items).count == pack.items.count)
    print(pack.rawValue,pack.items.count-1)
}
