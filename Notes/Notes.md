#  <#Notes#>
TODO (this branch):
- [ ] add whole-frame (instead of per-pixel) versions of min and max filters (#5)
- [ ] convert existing "mask" code to Metal (#6)


TODO:
- [ ] guess frequency based on buffer of frame diff (maybe just count, rather than fft?) (#7)
- [ ] add a picker to pick which camera (#8)
- [ ] add a slider to zoom (#9)
- [ ] HDR? maybe make a mask - everything over 1.0 == bright enough to process? (#10)
- [ ] refactor things so that previews work (#11)
- [ ] subsample input image if blur is big enough (#12)

## Notes on CIFilters and Metal
There is an annoyingly large number of ways to invoke a metal kernel from swift. In SwiftUI, you can apply a shader to a view easily. Consider this metal filter:
```
[[ stitchable ]] half4 mult(float2 position, half4 currentColor, float frac) {
    auto result = currentColor;
    result.rgb *= frac;
    return result;
}
```

we can apply it to a view like this:
```
MyView().colorEffect(ShaderLibrary.mult(.float(1.30)))
```

but I don't know how to use it that easily on a plain `CIImage`. We can make a filter class for it:
```class CIMultFilter: CIFilter {
    var inputImage: CIImage?
    var inputIntensity: Float = 1.0
    
    // Create the kernel statically so it is compiled/loaded only once
    static var colorKernel: CIColorKernel = {
        let url = Bundle.main.url(forResource: "default", withExtension: "metallib")!
        let data = try! Data(contentsOf: url)
        return try! CIColorKernel(functionName: "mult", fromMetalLibraryData: data)
    }()
    
    override var outputImage: CIImage? {
        guard let input = inputImage else { return nil }
        
        // Pass the image extent and arguments into apply(_:arguments:options:)
        return CIMultFilter.colorKernel.apply(
            extent: input.extent,
            arguments: [input, inputIntensity]
        )
    }
}
```

and then call it like this:
```
        let filter = CIMultFilter()
        filter.inputImage = frame
        filter.frac = 0.01
        let output = filter.outputImage!.cropped(to: frame.extent)
        self.prevFrame = output
        return output
```
...but for some reason, running that kernel only sends in an input color, not a position. So we have to change the kernel to this:
```
[[ stitchable ]] half4 mult2(half4 currentColor, float frac) {
    auto result = currentColor;
    result.rgb *= frac;
    return result;
}

```

for my temporal filter, I need to blend between 2 (or N) images. for 2 images, I can subclass `CIBlendKernel` , in which case my Metal kernel returns a `float4` (not half4?) and takes 2 parameters of type `sample_t` instead of `half4` .

## Resources on the web
Info on dealing with high-frame-rate video:
https://stackoverflow.com/questions/42116314/ios-synchronizing-frames-from-camera-and-motion-data

Info on implementing sheet views:
https://21zerixpm.medium.com/bottom-sheets-in-swiftui-modal-presentations-done-right-bc4ab6825d02
https://www.createwithswift.com/exploring-interactive-bottom-sheets-in-swiftui/

Info on writing metal image filters:
https://gostrobrod.medium.com/mtl-s01e13-metal-stitching-functions-e878f8c33c5a
https://blog.jacobstechtavern.com/p/metal-in-swiftui-how-to-write-shaders
https://blog.jacobstechtavern.com/p/advanced-core-image
https://www.createwithswift.com/custom-parameters-and-animation-with-metal-shaders/
https://developer.apple.com/documentation/coreimage/writing-custom-kernels
https://medium.com/@shu223/core-image-filters-with-metal-71afd6377f4



TODO (for previews): get rid of view dependencies on whole model, just use the parts they need(?)



