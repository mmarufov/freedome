import simd

typealias V = SIMD2<Float>
typealias Color = SIMD4<Float>

struct Vertex {
    var color: Color
    var p, uv: V
    var mode, aux: Float
    @inline(__always)
    init(_ p: V, _ color: Color, _ uv: V = .zero, _ mode: Float = 0, _ aux: Float = 0) {
        self.p = p
        self.color = color
        self.uv = uv
        self.mode = mode
        self.aux = aux
    }
}

final class Mesh {
    var vertices: [Vertex] = []
    @inline(__always)
    func tri(_ a: Vertex, _ b: Vertex, _ c: Vertex) {
        vertices.append(a)
        vertices.append(b)
        vertices.append(c)
    }
    @inline(__always)
    func quad(_ a: Vertex, _ b: Vertex, _ c: Vertex, _ d: Vertex) {
        tri(a,b,c)
        tri(a,c,d)
    }
}
