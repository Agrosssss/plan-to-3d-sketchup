# Celosia AG - celosia de lamas verticales de aluminio negro, de losa a losa
# Uso: dibuja la linea de la celosia a nivel del suelo terminado, en el plano donde van
# las lamas, en la etiqueta 'AG - CELOSIA'. Puede tener quiebres. El script de muros
# deja ese tramo abierto en toda su altura si la linea esta dibujada antes.
# Selecciona las lineas o el DWG importado entero (sin explotarlo), pega este script en
# la Consola Ruby y pulsa Enter. Todo se deshace con un solo Ctrl+Z.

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



module CelosiaAG
  # ---- medidas (puedes cambiarlas) ----
  H          = 2.50.m   # de losa a losa (cara superior de la inferior a la cara inferior de la superior)
  POST_W     = 0.040.m  # montante principal 40x40 mm
  RAIL_W     = 0.040.m  # perfil superior: profundidad
  RAIL_H     = 0.040.m  # perfil superior: alto
  BOT_W      = 0.040.m  # perfil inferior 40x40 mm (apoyado en la losa)
  BOT_Z      = 0.0.m    # el perfil inferior va sobre la losa
  BAR_W      = 0.020.m  # lama: ancho visto
  BAR_D      = 0.040.m  # lama: profundidad
  BAR_STEP   = 0.080.m  # distancia entre ejes de lamas
  MAX_SPAN   = 3.00.m   # distancia maxima entre montantes principales
  TURN_DEG   = 20.0     # quiebre que obliga a poner montante
  COLOR      = [28, 28, 30] # aluminio negro

  def self.vscale(v, s)
    Geom::Vector3d.new(v.x * s, v.y * s, 0)
  end

  def self.material(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb)
    m
  end

  # caja horizontal de p0 a p1, ancho w, entre z0 y z1 (grupo)
  def self.box(ents, p0, p1, w, z0, z1, mat, name)
    v = Geom::Vector3d.new(p1.x - p0.x, p1.y - p0.y, 0)
    return nil if v.length < 0.001.m || (z1 - z0) < 0.001.m
    d = v.normalize
    n = d * Z_AXIS
    n.length = w / 2.0
    a = Geom::Point3d.new(p0.x, p0.y, z0)
    b = Geom::Point3d.new(p1.x, p1.y, z0)
    pts = [a.offset(n), b.offset(n), b.offset(n.reverse), a.offset(n.reverse)]
    g = ents.add_group
    g.name = name
    f = g.entities.add_face(pts)
    return nil unless f
    f.reverse! if f.normal.z < 0
    f.pushpull(z1 - z0)
    g.material = mat
    g
  end

  # componente vertical (montante o barrote) centrado en el origen
  def self.vertical_def(model, name, w, h, dp = nil)
    dp ||= w
    d = model.definitions[name]
    if d.nil? || d.entities.length == 0 || (d.bounds.depth - h).abs > 0.001.m || (d.bounds.width - w).abs > 0.001.m || (d.bounds.height - dp).abs > 0.001.m
      d ||= model.definitions.add(name)
      d.entities.clear!
      hw = w / 2.0
      hd = dp / 2.0
      f = d.entities.add_face([[-hw, -hd, 0], [hw, -hd, 0], [hw, hd, 0], [-hw, hd, 0]])
      f.reverse! if f.normal.z < 0
      f.pushpull(h)
    end
    d
  end

  def self.place(ents, defn, p, dir, z, mat)
    y = Z_AXIS * dir
    t = Geom::Transformation.axes(Geom::Point3d.new(p.x, p.y, z), dir, y, Z_AXIS)
    i = ents.add_instance(defn, t)
    i.material = mat
    i
  end

  # cadenas de aristas conectadas, en orden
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

  def self.seg_dir(a, b)
    v = Geom::Vector3d.new(b.x - a.x, b.y - a.y, 0)
    v.length > 0 ? v.normalize : X_AXIS.clone
  end

  def self.turn_angle(a, b, c)
    seg_dir(a, b).angle_between(seg_dir(b, c)).radians
  end

  # punto y direccion a una distancia s a lo largo de la polilinea
  def self.point_at(pts, s)
    acc = 0.0
    (0...pts.size - 1).each do |i|
      l = pts[i].distance(pts[i + 1])
      if acc + l >= s || i == pts.size - 2
        t = l > 0 ? (s - acc) / l : 0.0
        t = [[t, 0.0].max, 1.0].min
        p = Geom::Point3d.linear_combination(1 - t, pts[i], t, pts[i + 1])
        return [p, seg_dir(pts[i], pts[i + 1])]
      end
      acc += l
    end
    [pts.last, seg_dir(pts[-2], pts[-1])]
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Celosia AG', true)
    tmp, edges = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?('CELOSIA') && !n.include?('3D') }
    if edges.empty?
      model.abort_operation
      UI.messagebox('Selecciona las lineas de la celosia (o el DWG que las contiene).')
      return
    end
    ents = model.active_entities
    metal = material(model, 'Aluminio_Negro', COLOR)
    tag = model.layers['AG - CELOSIA 3D'] || model.layers.add('AG - CELOSIA 3D')
    post_def = vertical_def(model, 'Celosia_Montante', POST_W, H - RAIL_H)
    bar_top = H - RAIL_H
    bar_def = vertical_def(model, 'Celosia_Lama', BAR_W, bar_top - BOT_Z - BOT_W, BAR_D)
    count = 0
    nbars = 0
    chains(edges).each do |pts|
      next if pts.size < 2
      closed = pts.first.distance(pts.last) < 0.001.m
      grp = ents.add_group
      grp.name = 'Celosia'
      grp.layer = tag
      ge = grp.entities
      z = pts.map(&:z).sum / pts.size
      cum = [0.0]
      (1...pts.size).each { |i| cum << cum[-1] + pts[i - 1].distance(pts[i]) }
      keys = [0]
      (1...pts.size - 1).each do |i|
        keys << i if turn_angle(pts[i - 1], pts[i], pts[i + 1]) > TURN_DEG
      end
      keys << pts.size - 1
      keys.uniq!
      posts = []
      keys.each_with_index do |k, j|
        posts << cum[k]
        next if j == keys.size - 1
        l = cum[keys[j + 1]] - cum[k]
        n = (l / MAX_SPAN).ceil
        (1...n).each { |m| posts << cum[k] + l * m / n }
      end
      posts.pop if closed
      # montantes principales
      posts.each do |s|
        p, d = point_at(pts, s)
        place(ge, post_def, p, d, z, metal)
      end
      # barrotes repartidos entre montantes
      ps = posts.sort
      ps << cum[-1] if closed
      (0...ps.size - 1).each do |j|
        l = ps[j + 1] - ps[j]
        n = (l / BAR_STEP).ceil
        (1...n).each do |m|
          p, d = point_at(pts, ps[j] + l * m / n)
          place(ge, bar_def, p, d, z + BOT_Z + BOT_W, metal)
          nbars += 1
        end
      end
      # pasamanos y travesano inferior por tramo
      (0...pts.size - 1).each do |i|
        a = pts[i]
        b = pts[i + 1]
        next if a.distance(b) < 0.005.m
        d = seg_dir(a, b)
        e = vscale(d, RAIL_W / 2.0)
        box(ge, a.offset(e.reverse), b.offset(e), RAIL_W, z + H - RAIL_H, z + H, metal, 'Pasamanos')
        e2 = vscale(d, BOT_W / 2.0)
        box(ge, a.offset(e2.reverse), b.offset(e2), BOT_W, z + BOT_Z, z + BOT_Z + BOT_W, metal, 'Travesano')
      end
      count += 1
    end
    AGLineas.borrar(tmp)
    model.commit_operation
    UI.messagebox("Listo: #{count} celosia(s) con #{nbars} lamas en la etiqueta AG - CELOSIA 3D.")
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}")
  end
end

CelosiaAG.run
