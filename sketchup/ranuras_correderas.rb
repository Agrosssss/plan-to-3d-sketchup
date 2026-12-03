# Ranuras correderas AG - talla en una losa (grupo) la ranura del marco empotrado
# de las ventanas correderas.
# Uso: modela la losa como GRUPO y colocala en su sitio (cara superior al nivel del
# suelo). Selecciona el grupo de la losa (puedes seleccionar varios), pega este
# script en la Consola Ruby y pulsa Enter. Busca las lineas 'AG - VENT ...CORREDERA'
# del mismo contexto (sueltas o dentro del DWG importado) a la altura de su cara superior.
# Todo se deshace con un solo Ctrl+Z.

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



module RanurasAG
  RANURA_P = 0.05.m   # profundidad (= marco embutido de la corredera)
  RANURA_A = 0.10.m   # ancho (= profundidad del marco corredera)

  def self.dir2(a, b)
    dx = b.x - a.x
    dy = b.y - a.y
    l = Math.sqrt(dx * dx + dy * dy)
    l > 0 ? [dx / l, dy / l] : [1.0, 0.0]
  end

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
      pts = [v.position]
      cur_v = v
      cur_e = e
      loop do
        visited[cur_e] = true
        cur_v = cur_e.other_vertex(cur_v)
        pts << cur_v.position
        break if deg.call(cur_v) != 2
        nxt = cur_v.edges.find { |x| set[x] && !visited[x] }
        break unless nxt
        cur_e = nxt
      end
      out << pts
    end
    out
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
    (0...n).map { |i| off.call(i, w / 2.0) } + (0...n).map { |i| off.call(i, -w / 2.0) }.reverse
  end

  def self.run
    model = Sketchup.active_model
    losas = model.selection.select { |x| x.is_a?(Sketchup::Group) || x.is_a?(Sketchup::ComponentInstance) }
    if losas.empty?
      UI.messagebox('Selecciona el grupo de la losa.')
      return
    end
    model.start_operation('Ranuras correderas', true)
    # lineas de correderas de todo el contexto (sueltas o dentro del DWG importado)
    tmp, ce = AGLineas.recoger(model, model.active_entities.to_a) { |x| x.include?('VENT') && x.include?('CORREDERA') && !x.include?(' 3D') }
    inside_ok = [Sketchup::Face::PointInside, Sketchup::Face::PointOnEdge, Sketchup::Face::PointOnVertex]
    nr = 0
    fuera = 0
    losas.each do |g|
      ents = g.respond_to?(:definition) ? g.definition.entities : g.entities
      ents = g.entities if g.is_a?(Sketchup::Group)
      tr = g.transformation
      inv = tr.inverse
      ztop = g.bounds.max.z
      chains(ce).each do |cp|
        next if cp.size < 2
        next unless (cp.map(&:z).min - ztop).abs < 0.02.m
        poly = franja(cp, RANURA_A).map { |q| Geom::Point3d.new(q[0], q[1], ztop).transform(inv) }
        zl = poly[0].z
        sup = ents.grep(Sketchup::Face).select { |f| f.normal.z > 0.99 && (f.vertices[0].position.z - zl).abs < 0.002.m }
        host = sup.find { |f| poly.all? { |q| inside_ok.include?(f.classify_point(q)) } }
        unless host
          fuera += 1
          next
        end
        fr = ents.add_face(poly)
        next unless fr
        fr.reverse! if fr.normal.z < 0
        fr.pushpull(-RANURA_P)
        nr += 1
      end
    end
    AGLineas.borrar(tmp)
    model.commit_operation
    msg = "Listo: #{nr} ranura(s) de corredera talladas en la losa."
    msg += "\nOjo: #{fuera} corredera(s) quedaban fuera del borde de la losa y se saltaron." if fuera > 0
    UI.messagebox(msg)
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

RanurasAG.run
