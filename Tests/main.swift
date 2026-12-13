import CoreImage
import Foundation
import ImageIO

let context = CIContext()
var cases = 0
for (width,height) in [(1080,1920),(2160,3840),(3024,4032),(720,1280),(1440,1920),(1920,1080)] {
    let extent = CGRect(x:0,y:0,width:width,height:height)
    let source = CIImage(color: CIColor(red:0.35,green:0.5,blue:0.7)).cropped(to:extent)
    for vertical in [true,false] {
        let f = Frame(extent,vertical:vertical)
        precondition(f.width * (vertical ? 16:9) == f.height * (vertical ? 9:16))
        precondition(f.width % 2 == 0 && f.height % 2 == 0)
        precondition(f.crop.midX == extent.midX && f.crop.midY == extent.midY)
        precondition(extent.contains(f.crop))
        precondition(CGFloat(f.width) <= f.crop.width && CGFloat(f.height) <= f.crop.height)
        cases += 1
        let image = f.render(source)
        precondition(image.extent == CGRect(x:0,y:0,width:f.width,height:f.height))
        if width == 1080 && CommandLine.arguments.contains("--jpeg") {
            guard let jpeg = context.jpegRepresentation(of:image,colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!),
                  let reader = CGImageSourceCreateWithData(jpeg as CFData,nil),
                  let result = CGImageSourceCreateImageAtIndex(reader,0,nil) else { print("JPEG round trip failed"); exit(1) }
            print("JPEG",result.width,result.height)
            precondition(result.width == f.width && result.height == f.height)
        }
    }
}
print("Passed",cases,"crop checks")
