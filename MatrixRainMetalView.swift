import ScreenSaver
import Metal
import MetalKit
import CoreGraphics
import CoreText

@objc(MatrixRainMetalView)
public class MatrixRainMetalView: ScreenSaverView, MTKViewDelegate {
    
    private var metalView: MTKView!
    private var device: MTLDevice!
    private var commandQueue: MTLCommandQueue!
    private var pipelineState: MTLRenderPipelineState!
    private var additivePipelineState: MTLRenderPipelineState!
    private var vertexBuffer: MTLBuffer!
    private var time: Float = 0
    
    // Character rendering
    private var characterTexture: MTLTexture!
    private let characters = "アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワヲン0123456789"
    private var columns: [Column] = []
    
    struct Vertex {
        var position: SIMD2<Float>
        var texCoord: SIMD2<Float>
        var color: SIMD4<Float>
    }
    
    struct CharacterInfo {
        var char: Character
        var isMirrored: Bool
    }
    
    class Column {
        var x: Float
        var y: Float
        var speed: Float
        var chars: [CharacterInfo]
        var length: Int
        
        init(x: Float, screenHeight: Float) {
            self.x = x
            self.y = -Float.random(in: 0...screenHeight)
            self.speed = Float.random(in: 50...150)
            // Increased length range: 15 to 60
            self.length = Int.random(in: 15...60)
            self.chars = []
        }
        
        func update(deltaTime: Float, allChars: String) {
            y += speed * deltaTime
            
            // Regenerate if off screen
            if chars.isEmpty || y > 2000 {
                // Re-roll length for variety on respawn
                self.length = Int.random(in: 15...60)
                chars = (0..<length).map { _ in
                    CharacterInfo(
                        char: allChars.randomElement() ?? "A",
                        isMirrored: Float.random(in: 0...1) < 0.65
                    )
                }
            }
        }
    }
    
    public override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        print("DEBUG: MatrixRainMetalView init called. Frame: \(frame), Preview: \(isPreview)")
        
        animationTimeInterval = 1.0 / 60.0
        
        // Setup Metal
        guard let metalDevice = MTLCreateSystemDefaultDevice() else {
            print("DEBUG: Metal not supported")
            return nil
        }
        
        device = metalDevice
        commandQueue = device.makeCommandQueue()
        
        // Create Metal view
        metalView = MTKView(frame: bounds, device: device)
        metalView.autoresizingMask = [.width, .height]
        metalView.delegate = self
        metalView.preferredFramesPerSecond = 60
        metalView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        metalView.isPaused = false
        metalView.enableSetNeedsDisplay = false
        
        addSubview(metalView)
        
        setupMetal()
        setupColumns()
        
        print("DEBUG: MatrixRainMetalView initialized successfully")
    }
    
    required public init?(coder: NSCoder) {
        super.init(coder: coder)
        print("DEBUG: init(coder) called")
    }
    
    private func setupMetal() {
        print("DEBUG: setupMetal called - FORCING FALLBACK for debugging")
        setupMetalFallback()
        createCharacterTexture()
    }
    
    private func setupPipelines(with library: MTLLibrary) throws {
        print("DEBUG: Setting up pipelines")
        guard let vertexFunction = library.makeFunction(name: "vertex_main"),
              let fragmentFunction = library.makeFunction(name: "fragment_main") else {
            print("DEBUG: Failed to find shader functions in library")
            throw NSError(domain: "MatrixRain", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing functions"])
        }
        
        // Standard pipeline (Alpha Blending)
        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.vertexFunction = vertexFunction
        pipelineDescriptor.fragmentFunction = fragmentFunction
        pipelineDescriptor.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        pipelineDescriptor.colorAttachments[0].isBlendingEnabled = true
        pipelineDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        pipelineDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        
        pipelineState = try device.makeRenderPipelineState(descriptor: pipelineDescriptor)
        
        // Additive pipeline (for Glow)
        guard let glowFragmentFunction = library.makeFunction(name: "fragment_glow") else {
            print("DEBUG: Failed to find fragment_glow")
            throw NSError(domain: "MatrixRain", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing fragment_glow"])
        }
        
        let additiveDescriptor = MTLRenderPipelineDescriptor()
        additiveDescriptor.vertexFunction = vertexFunction
        additiveDescriptor.fragmentFunction = glowFragmentFunction
        additiveDescriptor.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        additiveDescriptor.colorAttachments[0].isBlendingEnabled = true
        additiveDescriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        additiveDescriptor.colorAttachments[0].destinationRGBBlendFactor = .one
        
        additivePipelineState = try device.makeRenderPipelineState(descriptor: additiveDescriptor)
        print("DEBUG: Pipelines created successfully")
    }
    
    private func setupMetalFallback() {
        print("DEBUG: Using fallback shaders")
        let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;
        
        struct Vertex {
            float2 position;
            float2 texCoord;
            float4 color;
        };
        
        struct VertexOut {
            float4 position [[position]];
            float2 texCoord;
            float4 color;
        };
        
        vertex VertexOut vertex_main(const device Vertex* vertices [[buffer(0)]],
                                      uint vid [[vertex_id]]) {
            VertexOut out;
            out.position = float4(vertices[vid].position, 0.0, 1.0);
            out.texCoord = vertices[vid].texCoord;
            out.color = vertices[vid].color;
            return out;
        }
        
        fragment float4 fragment_main(VertexOut in [[stage_in]],
                                       texture2d<float> texture [[texture(0)]]) {
            constexpr sampler textureSampler(mag_filter::linear, min_filter::linear);
            float4 texColor = texture.sample(textureSampler, in.texCoord);
            return float4(in.color.rgb * texColor.a, texColor.a * in.color.a);
        }
        
        fragment float4 fragment_glow(VertexOut in [[stage_in]]) {
            float2 center = float2(0.5, 0.5);
            float dist = distance(in.texCoord, center);
            float glow = 1.0 - smoothstep(0.0, 0.5, dist);
            glow = pow(glow, 2.0);
            return float4(in.color.rgb, in.color.a * glow);
        }
        """
        
        do {
            let library = try device.makeLibrary(source: shaderSource, options: nil)
            try setupPipelines(with: library)
        } catch {
            print("DEBUG: Fallback failed: \(error)")
        }
    }
    
    private func createCharacterTexture() {
        print("DEBUG: Creating character texture")
        let fontSize: CGFloat = 24
        let textureSize = CGSize(width: 512, height: 512)
        
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: Int(textureSize.width),
            height: Int(textureSize.height),
            bitsPerComponent: 8,
            bytesPerRow: Int(textureSize.width) * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            print("DEBUG: Failed to create CGContext")
            return
        }
        
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        context.fill(CGRect(origin: .zero, size: textureSize))
        
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, fontSize, nil)
        let charsPerRow = 16
        let cellWidth = textureSize.width / CGFloat(charsPerRow)
        let cellHeight = textureSize.height / CGFloat(charsPerRow)
        
        for (index, char) in characters.enumerated() {
            let row = index / charsPerRow
            let col = index % charsPerRow
            
            let x = CGFloat(col) * cellWidth
            let y = textureSize.height - (CGFloat(row) + 1) * cellHeight
            
            let attributedString = NSAttributedString(
                string: String(char),
                attributes: [.font: font, .foregroundColor: NSColor.white]
            )
            
            let line = CTLineCreateWithAttributedString(attributedString)
            let bounds = CTLineGetImageBounds(line, context)
            
            let xOffset = (cellWidth - bounds.width) / 2
            let yOffset = (cellHeight - bounds.height) / 2
            
            context.textPosition = CGPoint(x: x + xOffset, y: y + yOffset + 4)
            CTLineDraw(line, context)
        }
        
        let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: Int(textureSize.width),
            height: Int(textureSize.height),
            mipmapped: false
        )
        textureDescriptor.usage = [.shaderRead]
        
        guard let texture = device.makeTexture(descriptor: textureDescriptor),
              let data = context.data else {
            print("DEBUG: Failed to create Metal texture")
            return
        }
        
        texture.replace(
            region: MTLRegionMake2D(0, 0, Int(textureSize.width), Int(textureSize.height)),
            mipmapLevel: 0,
            withBytes: data,
            bytesPerRow: Int(textureSize.width) * 4
        )
        
        characterTexture = texture
        print("DEBUG: Character texture created successfully")
    }
    
    private func setupColumns() {
        print("DEBUG: Setting up columns")
        let columnWidth: Float = 20
        let columnCount = Int(Float(bounds.width) / columnWidth)
        
        columns = (0..<columnCount).map { i in
            Column(x: Float(i) * columnWidth, screenHeight: Float(bounds.height))
        }
        print("DEBUG: Created \(columns.count) columns")
    }
    
    public override func animateOneFrame() {
        time += 0.016
        for column in columns {
            column.update(deltaTime: 0.016, allChars: characters)
        }
    }
    
    public override func resize(withOldSuperviewSize oldSize: NSSize) {
        super.resize(withOldSuperviewSize: oldSize)
        print("DEBUG: resize called. New bounds: \(bounds)")
        metalView?.frame = bounds
        setupColumns()
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        // print("DEBUG: draw called") // Commented out to avoid spam, but useful if needed
        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let renderPassDescriptor = view.currentRenderPassDescriptor,
              let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            return
        }
        
        var vertices: [Vertex] = []
        var glowVertices: [Vertex] = []
        let charSize: Float = 16
        
        for column in columns {
            for (i, charInfo) in column.chars.enumerated() {
                let y = column.y - Float(i) * charSize
                
                if y < -charSize || y > Float(bounds.height) + charSize { continue }
                
                let w = Float(bounds.width)
                let h = Float(bounds.height)
                
                let x0 = column.x
                let x1 = column.x + charSize
                let y0 = y
                let y1 = y + charSize
                
                let vx0 = (x0 / w) * 2 - 1
                let vx1 = (x1 / w) * 2 - 1
                let vy0 = 1 - (y0 / h) * 2
                let vy1 = 1 - (y1 / h) * 2
                
                // Calculate color
                var color: SIMD4<Float>
                
                // Extended white head: first 3 chars are mostly white
                if i < 3 {
                    // Pure White-ish
                    color = SIMD4<Float>(0.8, 1.0, 0.8, 1.0)
                } else if i < 8 {
                    // Gradual transition: White to Green over next 5 chars
                    let t = Float(i - 3) / 5.0
                    let whiteComp = 0.8 * (1.0 - t)
                    let alpha = 1.0 - (Float(i) / Float(column.length))
                    color = SIMD4<Float>(whiteComp, 1.0, whiteComp, alpha)
                } else {
                    // Tail: Standard Matrix Green fading out
                    let alpha = 1.0 - (Float(i) / Float(column.length))
                    color = SIMD4<Float>(0.0, 1.0, 0.0, alpha)
                }
                
                // UVs
                let index = characters.firstIndex(of: charInfo.char) ?? characters.startIndex
                let charIndex = characters.distance(from: characters.startIndex, to: index)
                
                let charsPerRow = 16
                let row = charIndex / charsPerRow
                let col = charIndex % charsPerRow
                
                var u0 = Float(col) / Float(charsPerRow)
                var v0 = Float(row) / Float(charsPerRow)
                var u1 = u0 + (1.0 / Float(charsPerRow))
                var v1 = v0 + (1.0 / Float(charsPerRow))
                
                if charInfo.isMirrored {
                    let temp = u0
                    u0 = u1
                    u1 = temp
                }
                
                vertices.append(Vertex(position: SIMD2(vx0, vy0), texCoord: SIMD2(u0, v0), color: color))
                vertices.append(Vertex(position: SIMD2(vx1, vy0), texCoord: SIMD2(u1, v0), color: color))
                vertices.append(Vertex(position: SIMD2(vx0, vy1), texCoord: SIMD2(u0, v1), color: color))
                
                vertices.append(Vertex(position: SIMD2(vx1, vy0), texCoord: SIMD2(u1, v0), color: color))
                vertices.append(Vertex(position: SIMD2(vx1, vy1), texCoord: SIMD2(u1, v1), color: color))
                vertices.append(Vertex(position: SIMD2(vx0, vy1), texCoord: SIMD2(u0, v1), color: color))
                
                if i == 0 {
                    // White/Green glow for the head
                    let glowColor = SIMD4<Float>(0.6, 1.0, 0.6, 0.5)
                    let glowSize = charSize * 2.5
                    let glowOffset = (glowSize - charSize) / 2
                    
                    let gx0 = column.x - glowOffset
                    let gx1 = column.x + charSize + glowOffset
                    let gy0 = y - glowOffset
                    let gy1 = y + charSize + glowOffset
                    
                    let gvx0 = (gx0 / w) * 2 - 1
                    let gvx1 = (gx1 / w) * 2 - 1
                    let gvy0 = 1 - (gy0 / h) * 2
                    let gvy1 = 1 - (gy1 / h) * 2
                    
                    // Use 0-1 UVs for the procedural glow shader
                    glowVertices.append(Vertex(position: SIMD2(gvx0, gvy0), texCoord: SIMD2(0, 0), color: glowColor))
                    glowVertices.append(Vertex(position: SIMD2(gvx1, gvy0), texCoord: SIMD2(1, 0), color: glowColor))
                    glowVertices.append(Vertex(position: SIMD2(gvx0, gvy1), texCoord: SIMD2(0, 1), color: glowColor))
                    
                    glowVertices.append(Vertex(position: SIMD2(gvx1, gvy0), texCoord: SIMD2(1, 0), color: glowColor))
                    glowVertices.append(Vertex(position: SIMD2(gvx1, gvy1), texCoord: SIMD2(1, 1), color: glowColor))
                    glowVertices.append(Vertex(position: SIMD2(gvx0, gvy1), texCoord: SIMD2(0, 1), color: glowColor))
                }
            }
        }
        
        if !glowVertices.isEmpty {
            let glowBuffer = device.makeBuffer(
                bytes: glowVertices,
                length: glowVertices.count * MemoryLayout<Vertex>.stride,
                options: []
            )
            
            renderEncoder.setRenderPipelineState(additivePipelineState)
            renderEncoder.setVertexBuffer(glowBuffer, offset: 0, index: 0)
            // No texture needed for procedural glow
            renderEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: glowVertices.count)
        }
        
        if !vertices.isEmpty {
            let vertexBuffer = device.makeBuffer(
                bytes: vertices,
                length: vertices.count * MemoryLayout<Vertex>.stride,
                options: []
            )
            
            renderEncoder.setRenderPipelineState(pipelineState)
            renderEncoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
            renderEncoder.setFragmentTexture(characterTexture, index: 0)
            renderEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        }
        
        renderEncoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
