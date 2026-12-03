# Losa AG - losa de hormigon a partir de contornos cerrados, con huecos y ranuras
# Uso: dibuja el CONTORNO de la losa (cara superior, a nivel del suelo) en la etiqueta
# 'AG - LOSA 20CM'. Los huecos (escalera, ascensor, patinillos) se dibujan como
# contornos cerrados por dentro, en la misma etiqueta. Las ventanas correderas que
# llegan al suelo dejan su ranura de 5 cm para el marco empotrado.
# Selecciona las lineas o el DWG importado entero (sin explotarlo), pega este script
# en la Consola Ruby y pulsa Enter. Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end

module LosaAG
  ESPESOR = 0.20.m          # espesor de la losa
  BAJA    = true            # true: la linea es la cara superior y la losa crece hacia abajo
  COLOR   = [168, 166, 160] # hormigon
  RANURA_P = 0.05.m         # profundidad de la ranura de las correderas (= marco embutido)
  RANURA_A = 0.10.m         # ancho de la ranura (= profundidad del marco corredera)

  def self.chains(edges)
    set = {}
    edges.each { |e| set[e] = true }
    deg = lambda { |v| v.edges.count { |x| set[x] } }
    visited = {}
    out = []
    edges.each do |seed|
      next if visited[seed]
      v = seed.start
      e = seed
      guard = { seed => true }
      loop do
        break if deg.call(v) != 2
        nb = v.edges.select { |x| set[x] && !visited[x] && x != e }
        break if nb.size != 1 || guard[nb[0]]
        e = nb[0]
        guard[e] = true
        v = e.other_vertex(v)
      end
      verts = [v]
      cur_v = v
      cur_e = e
      loop do
        visited[cur_e] = true
        cur_v = cur_e.other_vertex(cur_v)
        verts << cur_v
        break if deg.call(cur_v) != 2
        nxt = cur_v.edges.find { |x| set[x] && !visited[x] }
        break unless nxt
        cur_e = nxt
      end
      out << verts
    end
    out
  end

  def self.dir2(a, b)
    dx = b.x - a.x
    dy = b.y - a.y
    l = Math.sqrt(dx * dx + dy * dy)
    l > 0 ? [dx / l, dy / l] : [1.0, 0.0]
  end

  # contorno de la franja de ancho w alrededor de una polilinea, con ingletes
  def self.franja(pts, w)
    n = pts.size
    segn = (0...n - 1).map { |i| d = dir2(pts[i], pts[i + 1]); [-d[1], d[0]] }
    off = lambda do |i, o|
      p = pts[i]
      if i == 0 then nv = segn[0]; [p.x + nv[0] * o, p.y + nv[1] * o]
      elsif i == n - 1 then nv = segn[-1]; [p.x + nv[0] * o, p.y + nv[1] * o]
      else
        a = segn[i - 1]
        b = segn[i]
        k = 1.0 + a[0] * b[0] + a[1] * b[1]
        k = 1.0 if k < 0.05
        [p.x + (a[0] + b[0]) * o / k, p.y + (a[1] + b[1]) * o / k]
      end
    end
    izq = (0...n).map { |i| off.call(i, w / 2.0) }
    der = (0...n).map { |i| off.call(i, -w / 2.0) }.reverse
    izq + der
  end

  def self.area(pts)
    a = 0.0
    pts.each_with_index { |p, i| q = pts[(i + 1) % pts.size]; a += p.x * q.y - q.x * p.y }
    a / 2.0
  end

  def self.inside?(pt, poly)
    c = false
    j = poly.size - 1
    poly.each_with_index do |pi, i|
      pj = poly[j]
      if ((pi.y > pt.y) != (pj.y > pt.y)) &&
         (pt.x < (pj.x - pi.x) * (pt.y - pi.y) / (pj.y - pi.y) + pi.x)
        c = !c
      end
      j = i
    end
    c
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Losa AG', true)
    tmp, edges = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?('LOSA') && !n.include?(' 3D') }
    if edges.empty?
      model.abort_operation
      UI.messagebox("Selecciona los contornos de losa (etiqueta 'AG - LOSA 20CM') o el DWG que los contiene.")
      return
    end
    mat = model.materials['Losa_Hormigon'] || model.materials.add('Losa_Hormigon')
    mat.color = Sketchup::Color.new(*COLOR) unless mat.texture
    tag = model.layers['AG - LOSA 3D'] || model.layers.add('AG - LOSA 3D')
    # el grupo temporal pasa a ser la losa: solo contiene lineas de losa, no se mezclan con nada
    g = tmp
    g.delete_attribute('AG', 'tmp')
    g.name = 'Losa'
    g.layer = tag
    ents = g.entities
    ents.grep(Sketchup::Edge).each { |e| e.layer = model.layers[0] }
    # 1) SketchUp encuentra las caras cerradas
    ents.grep(Sketchup::Edge).each { |e| e.find_faces if e.valid? }
    faces = ents.grep(Sketchup::Face)
    if faces.empty?
      model.abort_operation
      UI.messagebox('No encontre ningun contorno cerrado. Revisa que las lineas de la losa cierren.')
      return
    end
    # 2) huecos: caras cuyo borde exterior es el borde interior de otra cara
    huecos = faces.select do |f|
      f.outer_loop.edges.all? do |e|
        otra = e.faces.find { |x| x != f }
        otra && !otra.outer_loop.edges.include?(e)
      end
    end
    nh = huecos.size
    huecos.each { |f| f.erase! if f.valid? }
    # 3) unir caras de losa separadas por lineas interiores y quitar lineas sueltas
    ents.grep(Sketchup::Edge).each do |e|
      next unless e.valid?
      e.erase! if e.faces.size == 2 && e.faces.all? { |f| f.normal.parallel?(Z_AXIS) }
    end
    ents.grep(Sketchup::Edge).each { |e| e.erase! if e.valid? && e.faces.empty? }
    # 4) espesor (la linea es la cara superior)
    ents.grep(Sketchup::Face).each do |f|
      next unless f.valid?
      f.reverse! if f.normal.z < 0
      f.pushpull(BAJA ? -ESPESOR : ESPESOR)
    end
    g.material = mat
    # 5) ranuras de las correderas con marco empotrado (lineas sueltas o dentro del DWG)
    tc, ce = AGLineas.recoger(model, model.active_entities.to_a) { |x| x.include?('VENT') && x.include?('CORREDERA') && !x.include?(' 3D') }
    corr = chains(ce).map { |vs| vs.map(&:position) }.select { |c| c.size >= 2 }
    ok_pt = [Sketchup::Face::PointInside, Sketchup::Face::PointOnEdge, Sketchup::Face::PointOnVertex]
    nr = 0
    corr.each do |cp|
      zc = cp.map(&:z).min
      sup = ents.grep(Sketchup::Face).select { |f| f.normal.z > 0.99 && (f.vertices[0].position.z - zc).abs < 0.02.m }
      next if sup.empty?
      zt = sup[0].vertices[0].position.z
      poly = franja(cp, RANURA_A).map { |q| Geom::Point3d.new(q[0], q[1], zt) }
      host = sup.find { |f| poly.all? { |q| ok_pt.include?(f.classify_point(q)) } }
      next unless host
      fr = ents.add_face(poly)
      next unless fr
      fr.reverse! if fr.normal.z < 0
      fr.pushpull(-RANURA_P)
      nr += 1
    end
    AGLineas.borrar(tc)
    model.commit_operation
    UI.messagebox("Listo: losa de #{(ESPESOR.to_m * 100).round} cm en la etiqueta AG - LOSA 3D, con #{nh} hueco(s) y #{nr} ranura(s) de corredera.")
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

LosaAG.run
