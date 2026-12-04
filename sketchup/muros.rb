# Muros AG - muros constructivos por capas (tipos A, F y G)
# Uso: dibuja el EJE del muro a nivel de suelo, en la etiqueta de su tipo:
#   'AG - MURO 10CM'  -> A  (S-10), tabique de placas 98 mm
#   'AG - MURO 20CM'  -> F  (G180-20), placa + mortero + gero + lana + placa 200 mm
#   'AG - MURO PARKING' -> hormigon 300 mm, de su cota (Elevacion) hasta HASTA_Z.
#                        Una LINEA inclinada (Inicio Z distinto de Fin Z) en esa capa es un muro
#                        de desnivel: va de la Z baja a la Z alta (p. ej. de -2.7 a -1.7).
#   'AG - MURO 30CM'  -> G  exterior 300 mm (version de F). Por defecto la linea es la
#                        CARA EXTERIOR del muro y el muro crece hacia dentro.
# Seleccionalas (puedes mezclar tipos), pega este script en la Consola Ruby y
# pulsa Enter. Los huecos se abren solos donde haya puertas ya colocadas con los
# scripts (componentes Puerta_1/2/3) o lineas de PUERTA, VENT o CELOSIA sobre el muro. Todo se deshace con un solo Ctrl+Z.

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



module MurosAG
  ALTO      = 2.50.m   # altura del muro desde la linea (suelo) hasta la losa superior
  PUERTA_H  = 2.10.m   # altura del hueco de puertas (lineas con PUERTA en la etiqueta)
  VENT_H    = 2.10.m   # altura del dintel de ventanas (lineas con VENT en la etiqueta)
  TURN_TOL  = 0.5      # grados: por debajo se considera tramo recto
  TAPA      = 12.5     # mm: placa que cierra los extremos libres del muro
  HASTA_Z   = 0.0.m    # muro de parking: cota fija de coronacion (0.0 = calle; +1.0 = planta baja)
  LINEA_EXTERIOR = :cara_exterior  # muro de 30: la linea es la :cara_exterior del muro o su :eje

  # materiales [nombre, color]
  MAT = {
    placa:    ['Muro_Placa_yeso',   [236, 235, 231]],
    lana:     ['Muro_Lana_mineral', [222, 196, 92]],
    gero:     ['Muro_Gero',         [176, 94, 62]],
    mortero:  ['Muro_Mortero',      [150, 148, 141]],
    monocapa: ['Muro_Monocapa_ext', [233, 228, 216]],
    hormigon: ['Muro_Hormigon',     [178, 175, 168]]
  }

  # capas de un lado al otro, en mm. Para el de 30 cm el primer lado es el EXTERIOR.
  # :aire = camara sin geometria
  TIPOS = {
    'MURO 10CM' => { nombre: 'Muro A 10 cm (S-10)', capas: [[:placa, 12.5], [:placa, 12.5], [:lana, 48], [:placa, 12.5], [:placa, 12.5]] },
    'MURO 20CM' => { nombre: 'Muro F 20 cm (G180-20)', capas: [[:placa, 12.5], [:mortero, 15], [:gero, 125], [:lana, 35], [:placa, 12.5]] },
    'MURO PARKING' => { nombre: 'Muro parking 30 cm (hormigon)', exterior: true, hasta: true,
                        capas: [[:hormigon, 300]] },
    'MURO 30CM' => { nombre: 'Muro G 30 cm (exterior)', exterior: true,
                     capas: [[:monocapa, 15], [:gero, 125], [:mortero, 15], [:aire, 20], [:lana, 100], [:placa, 12.5], [:placa, 12.5]] }
  }

  # puertas ya colocadas con los scripts: prefijo del componente => ancho del vano
  PUERTAS_COMP = { 'Puerta_1_' => 0.90.m, 'Puerta_2_' => 1.00.m, 'Puerta_3_' => 0.90.m }

  # segmento falso (como una linea) a partir de un componente de puerta
  Seg = Struct.new(:start, :end)
  Pos = Struct.new(:position)

  def self.material(model, key)
    name, rgb = MAT[key]
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb) unless m.texture
    m
  end

  def self.tipo_de(edge)
    n = edge.layer.name.upcase
    return nil if n.include?(' 3D')
    TIPOS.keys.find { |k| n.include?(k) }
  end

  # cadenas de aristas del mismo tipo; en un cruce sigue por la arista mas recta
  def self.chains(edges, all_set)
    set = {}
    edges.each { |e| set[e] = true }
    degall = lambda { |v| v.edges.count { |x| all_set[x] } }
    nextp = lambda do |v, e, used|
      cands = v.edges.select { |x| set[x] && x != e && !used[x] }
      next nil if cands.empty?
      # un solo tramo del mismo tipo: seguir aunque haya otros muros llegando a ese punto
      next cands[0] if cands.size == 1
      din = dir2(e.other_vertex(v).position, v.position)
      best = cands.min_by do |x|
        dx = dir2(v.position, x.other_vertex(v).position)
        Math.acos([[din[0] * dx[0] + din[1] * dx[1], 1.0].min, -1.0].max)
      end
      dx = dir2(v.position, best.other_vertex(v).position)
      ang = Math.acos([[din[0] * dx[0] + din[1] * dx[1], 1.0].min, -1.0].max) * 180 / Math::PI
      ang < 30 ? best : nil
    end
    visited = {}
    out = []
    edges.each do |seed|
      next if visited[seed]
      v = seed.start
      e = seed
      guard = { seed => true }
      loop do
        x = nextp.call(v, e, visited.merge(guard))
        break unless x
        e = x
        guard[e] = true
        v = e.other_vertex(v)
      end
      # ahora v es un extremo y e sale de v
      verts = [v]
      ces = []
      cur_v = v
      cur_e = e
      loop do
        visited[cur_e] = true
        ces << cur_e
        cur_v = cur_e.other_vertex(cur_v)
        verts << cur_v
        nxt = nextp.call(cur_v, cur_e, visited)
        break unless nxt
        cur_e = nxt
      end
      out << [verts, ces]
    end
    out
  end

  # vectores 2D como arrays [x, y]
  def self.dir2(a, b)
    dx = b.x - a.x
    dy = b.y - a.y
    l = Math.sqrt(dx * dx + dy * dy)
    l > 0 ? [dx / l, dy / l] : [1.0, 0.0]
  end

  def self.left(d)
    [-d[1], d[0]]
  end

  # desplazamiento en un vertice (inglete) para un offset o
  def self.miter(p, n_prev, n_next, o)
    return [p.x + n_next[0] * o, p.y + n_next[1] * o] if n_prev.nil?
    return [p.x + n_prev[0] * o, p.y + n_prev[1] * o] if n_next.nil?
    sx = n_prev[0] + n_next[0]
    sy = n_prev[1] + n_next[1]
    dot = n_prev[0] * n_next[0] + n_prev[1] * n_next[1]
    k = 1.0 + dot
    return [p.x + n_next[0] * o, p.y + n_next[1] * o] if k < 0.05 # casi 180 grados
    [p.x + sx * o / k, p.y + sy * o / k]
  end

  # prisma vertical a partir de 4 puntos 2D entre z0 y z1, agregado a un PolygonMesh
  def self.prism(mesh, q, z0, z1)
    area = 0.0
    4.times { |i| a = q[i]; b = q[(i + 1) % 4]; area += a[0] * b[1] - b[0] * a[1] }
    q = q.reverse if area < 0
    bot = q.map { |p| Geom::Point3d.new(p[0], p[1], z0) }
    top = q.map { |p| Geom::Point3d.new(p[0], p[1], z1) }
    mesh.add_polygon(bot.reverse)
    mesh.add_polygon(top)
    4.times do |i|
      j = (i + 1) % 4
      mesh.add_polygon([bot[i], bot[j], top[j], top[i]])
    end
  end

  # huecos (puertas/ventanas) sobre un tramo: lista de [t0, t1, z0, z1] relativos
  def self.huecos(openings, a, b, half_t, base_z, alto = ALTO)
    d = dir2(a, b)
    n = left(d)
    len = Math.sqrt((b.x - a.x)**2 + (b.y - a.y)**2)
    out = []
    openings.each do |oe, kind|
      p = oe.start.position
      q = oe.end.position
      od = dir2(p, q)
      next if (d[0] * od[1] - d[1] * od[0]).abs > 0.05 # no paralelo
      dist = lambda { |pt| ((pt.x - a.x) * n[0] + (pt.y - a.y) * n[1]).abs }
      next if dist.call(p) > half_t + 0.02.m || dist.call(q) > half_t + 0.02.m
      t0 = (p.x - a.x) * d[0] + (p.y - a.y) * d[1]
      t1 = (q.x - a.x) * d[0] + (q.y - a.y) * d[1]
      t0, t1 = [t0, t1].minmax
      t0 = [t0, 0.0].max
      t1 = [t1, len].min
      next if t1 - t0 < 0.05.m
      if kind == :puerta
        out << [t0, t1, 0.0, PUERTA_H]
      elsif kind == :celosia
        out << [t0, t1, 0.0, alto]
      else
        zs = [[p.z, q.z].min - base_z, 0.0].max
        out << [t0, t1, zs, VENT_H]
      end
    end
    out
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Muros AG', true)
    filtro_m = lambda { |n| !n.include?(' 3D') && TIPOS.keys.any? { |k| n.include?(k) } }
    # lineas de muro seleccionadas (sueltas o dentro del DWG): son las que se construyen
    sel_segs = AGLineas.segmentos(model.selection.to_a) { |n| filtro_m.call(n) }
    if sel_segs.empty?
      model.abort_operation
      UI.messagebox("Selecciona lineas en las etiquetas 'AG - MURO 10CM', 'AG - MURO 20CM' o 'AG - MURO 30CM' (o el DWG que las contiene).")
      return
    end
    mats = {}
    MAT.keys.each { |k| mats[k] = material(model, k) }
    parent = model.active_entities
    # huecos: lineas de PUERTA y VENT de todo el contexto, y puertas ya colocadas
    openings = AGLineas.segmentos(model.active_entities.to_a) { |n| !n.include?(' 3D') && (n.include?('PUERTA') || n.include?('VENT') || n.include?('CELOSIA')) }.map do |p, q, l|
      ln = l.name.upcase
      [Seg.new(Pos.new(p), Pos.new(q)), ln.include?('PUERTA') ? :puerta : (ln.include?('CELOSIA') ? :celosia : :ventana)]
    end
    parent.grep(Sketchup::ComponentInstance).each do |ci|
      pref = PUERTAS_COMP.keys.find { |k| ci.definition.name.start_with?(k) }
      next unless pref
      tr = ci.transformation
      o = tr.origin
      x = tr.xaxis
      w = PUERTAS_COMP[pref]
      e2 = Geom::Point3d.new(o.x + x.x * w, o.y + x.y * w, o.z)
      openings << [Seg.new(Pos.new(o), Pos.new(e2)), :puerta]
    end
    # todas las lineas de muro del contexto (seleccionadas o no), juntas en un grupo
    # temporal para resolver los encuentros; no se mezclan con puertas ni ventanas
    tmp_w, all_wall = AGLineas.recoger(model, model.active_entities.to_a) { |n| filtro_m.call(n) }
    all_set = {}
    all_wall.each { |e| all_set[e] = true }
    sel_set = {}
    all_wall.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      sel_set[e] = true if sel_segs.any? do |p, q, _l|
        d = Geom::Vector3d.new(q.x - p.x, q.y - p.y, q.z - p.z)
        d.length > 0 && m.distance_to_line([p, d]) < 0.002.m &&
          (m.x - p.x) * d.x + (m.y - p.y) * d.y >= -0.002.m && (m.x - q.x) * d.x + (m.y - q.y) * d.y <= 0.002.m
      end
    end
    # muro de desnivel: una linea inclinada en un muro con :hasta se aplana a su Z baja
    # y su altura es el desnivel (Z alta - Z baja)
    alto_fijo = {}
    all_wall.dup.each do |e|
      next unless e.valid?
      t = TIPOS[tipo_de(e)]
      next unless t && t[:hasta]
      p = e.start.position
      q = e.end.position
      dz = (q.z - p.z).abs
      next if dz < 0.02.m
      z0 = [p.z, q.z].min
      ne = tmp_w.entities.add_line(Geom::Point3d.new(p.x, p.y, z0), Geom::Point3d.new(q.x, q.y, z0))
      next unless ne
      ne.layer = e.layer
      alto_fijo[ne] = dz
      sel_set[ne] = true if sel_set[e]
      all_wall.delete(e)
      all_set.delete(e)
      e.erase!
      all_wall << ne
      all_set[ne] = true
    end
    # lado exterior del muro de 30: se decide con el contorno de la losa (AG - LOSA ...),
    # que SketchUp convierte en caras dentro de un grupo temporal. Si no hay losa,
    # se usa el centro de los muros cercanos (de la misma planta).
    tmp_l, _le = AGLineas.recoger(model, model.active_entities.to_a) { |n| n.include?('LOSA') && !n.include?(' 3D') }
    tmp_l.entities.grep(Sketchup::Edge).each { |e| e.find_faces if e.valid? }
    caras_losa = tmp_l.entities.grep(Sketchup::Face)
    dentro_losa = lambda do |x, y, z|
      pt = Geom::Point3d.new(x, y, z)
      caras_losa.any? do |f|
        pp = pt.project_to_plane(f.plane)
        next false if (pp.z - z).abs > 0.30.m
        [Sketchup::Face::PointInside, Sketchup::Face::PointOnEdge, Sketchup::Face::PointOnVertex].include?(f.classify_point(pp))
      end
    end
    wall_mid = all_wall.map { |e| [(e.start.position.x + e.end.position.x) / 2, (e.start.position.y + e.end.position.y) / 2] }
    centro_local = lambda do |x, y|
      cerca = wall_mid.select { |mx, my| Math.hypot(mx - x, my - y) < 15.m }
      cerca = wall_mid if cerca.empty?
      [cerca.sum { |m| m[0] } / cerca.size, cerca.sum { |m| m[1] } / cerca.size]
    end
    tapa = TAPA.to_f.mm
    # ---- 1) cadenas e informacion de cada muro ----
    infos = []
    all_wall.group_by { |e| [tipo_de(e), alto_fijo[e]] }.each do |(key, afijo), es|
      tipo = TIPOS[key]
      esp = tipo[:capas].sum { |c| c[1] }.to_f.mm
      chains(es, all_set).each do |verts, ces|
        next if verts.size < 2
        closed = verts.first == verts.last
        raw = verts.map(&:position)
        # quitar vertices alineados
        keep = [0]
        (1...raw.size - 1).each do |i|
          d1 = dir2(raw[keep[-1]], raw[i])
          d2 = dir2(raw[i], raw[i + 1])
          ang = Math.acos([[d1[0] * d2[0] + d1[1] * d2[1], 1.0].min, -1.0].max) * 180 / Math::PI
          keep << i if ang > TURN_TOL
        end
        keep << raw.size - 1
        pts = keep.map { |i| raw[i] }
        nseg = pts.size - 1
        normals = (0...nseg).map { |i| left(dir2(pts[i], pts[i + 1])) }
        sign = 1.0
        if tipo[:exterior]
          # votacion por tramos: el lado que cae dentro de la losa es el interior
          voto = 0
          (0...nseg).each do |i|
            mx = (pts[i].x + pts[i + 1].x) / 2
            my = (pts[i].y + pts[i + 1].y) / 2
            n = normals[i]
            pin = dentro_losa.call(mx + n[0] * 0.4.m, my + n[1] * 0.4.m, pts[i].z)
            min = dentro_losa.call(mx - n[0] * 0.4.m, my - n[1] * 0.4.m, pts[i].z)
            voto -= 1 if pin && !min   # interior a la izquierda: exterior a la derecha
            voto += 1 if min && !pin
          end
          if voto != 0
            sign = voto > 0 ? 1.0 : -1.0
          elsif closed
            area = 0.0
            (0...nseg).each { |i| area += pts[i].x * pts[i + 1].y - pts[i + 1].x * pts[i].y }
            sign = area > 0 ? -1.0 : 1.0
          else
            i = nseg / 2
            m = [(pts[i].x + pts[i + 1].x) / 2, (pts[i].y + pts[i + 1].y) / 2]
            cg = centro_local.call(m[0], m[1])
            n = normals[i]
            dl = (m[0] + n[0] - cg[0])**2 + (m[1] + n[1] - cg[1])**2
            dr = (m[0] - n[0] - cg[0])**2 + (m[1] - n[1] - cg[1])**2
            sign = dl > dr ? 1.0 : -1.0
          end
        end
        shift = (tipo[:exterior] && LINEA_EXTERIOR == :cara_exterior) ? -sign * esp / 2.0 : 0.0
        offs = []
        acc = esp / 2.0
        tipo[:capas].each do |k, mm|
          w = mm.to_f.mm
          offs << [k, sign * acc + shift, sign * (acc - w) + shift]
          acc -= w
        end
        infos << { key: key, tipo: tipo, esp: esp, verts: verts, raw: raw, pts: pts, closed: closed,
                   offs: offs, shift: shift, omax: offs.map { |o| [o[1], o[2]].max }.max,
                   omin: offs.map { |o| [o[1], o[2]].min }.min, sel: ces.any? { |e| sel_set[e] },
                   cap_s: false, cap_e: false, alto_fijo: afijo }
      end
    end
    # vertice -> muros que pasan por el (interior) o terminan en el
    through = Hash.new { |h, k| h[k] = [] }
    ending = Hash.new { |h, k| h[k] = [] }
    infos.each do |inf|
      vs = inf[:verts]
      r = inf[:raw]
      (1...vs.size - 1).each { |i| through[vs[i]] << [inf, dir2(r[i - 1], r[i + 1])] }
      through[vs[0]] << [inf, dir2(r[-2], r[1])] if inf[:closed] && vs.size > 2
      unless inf[:closed]
        ending[vs[0]] << [inf, dir2(r[0], r[1])]
        ending[vs[-1]] << [inf, dir2(r[-2], r[-1])]
      end
    end
    # ---- 2) encuentros: recortar contra el muro que recibe, o tapar si es extremo libre ----
    infos.each do |inf|
      next if inf[:closed] || !inf[:sel]
      [[0, 1, :cap_s], [-1, -2, :cap_e]].each do |ie, inext, capk|
        v = inf[:verts][ie]
        if v.edges.count { |x| all_set[x] } == 1
          inf[capk] = true
          next
        end
        host = through[v].find { |h| h[0] != inf }
        unless host
          host = ending[v].select { |h| h[0] != inf && h[0][:esp] > inf[:esp] + 0.001.m }.max_by { |h| h[0][:esp] }
        end
        next unless host
        hi, dh = host
        nh = left(dh)
        p0 = inf[:pts][ie]
        p1 = inf[:pts][inext]
        db = dir2(p0, p1)
        sn = (db[0] * dh[1] - db[1] * dh[0]).abs
        next if sn < 0.3
        face = (db[0] * nh[0] + db[1] * nh[1]) > 0 ? hi[:omax] : -hi[:omin]
        trim = face / sn
        seg = Math.sqrt((p1.x - p0.x)**2 + (p1.y - p0.y)**2)
        next if trim <= 0 || trim > seg - 0.01.m
        inf[:pts][ie] = Geom::Point3d.new(p0.x + db[0] * trim, p0.y + db[1] * trim, p0.z)
      end
    end
    # ---- 3) geometria de los muros seleccionados ----
    total = 0
    nh = 0
    infos.each do |inf|
      next unless inf[:sel]
      tipo = inf[:tipo]
      esp = inf[:esp]
      key = inf[:key]
      pts = inf[:pts]
      closed = inf[:closed]
      offs = inf[:offs]
      shift = inf[:shift]
      omax = inf[:omax]
      omin = inf[:omin]
      tag = model.layers["AG - #{key} 3D"] || model.layers.add("AG - #{key} 3D")
      base_z = pts.map(&:z).sum / pts.size
      alto = tipo[:hasta] ? (HASTA_Z - base_z) : ALTO
      alto = inf[:alto_fijo] if inf[:alto_fijo]
      next if alto < 0.05.m
      nseg = pts.size - 1
      normals = (0...nseg).map { |i| left(dir2(pts[i], pts[i + 1])) }
      grp = parent.add_group
      grp.name = tipo[:nombre]
      grp.layer = tag
      meshes = {}
      # huecos de cada tramo: [t0, t1, z0, z1, tapa_inicio, tapa_fin]
      lens = (0...nseg).map { |i| pts[i].distance(Geom::Point3d.new(pts[i + 1].x, pts[i + 1].y, pts[i].z)) }
      hs_all = (0...nseg).map do |i|
        huecos(openings, pts[i], pts[i + 1], shift != 0.0 ? esp : esp / 2.0, base_z, alto).map { |h| h + [true, true] }
      end
      # ventanas que doblan una esquina: el hueco sigue hasta el vertice, sin muro entremedio
      tol = esp + 0.10.m
      vtx = (1...nseg).to_a
      vtx << 0 if closed
      vtx.each do |j|
        ip = (j - 1) % nseg
        (hs_all[ip] || []).each do |hp|
          next unless hp[1] >= lens[ip] - tol
          hn = hs_all[j].find { |h| h[0] <= tol && (h[2] - hp[2]).abs < 0.05.m }
          next unless hn
          hp[1] = lens[ip]
          hp[5] = false
          hn[0] = 0.0
          hn[4] = false
        end
      end
      (0...nseg).each do |i|
        a = pts[i]
        b = pts[i + 1]
        d = dir2(a, b)
        len = Math.sqrt((b.x - a.x)**2 + (b.y - a.y)**2)
        np = i > 0 ? normals[i - 1] : (closed ? normals[nseg - 1] : nil)
        nn = i < nseg - 1 ? normals[i + 1] : (closed ? normals[0] : nil)
        n = normals[i]
        hs = hs_all[i]
        nh += hs.count { |h| h[4] }
        cuts = ([0.0, len] + hs.flat_map { |h| [h[0], h[1]] }).uniq.sort
        pt = lambda do |t, o|
          if t <= 0.0001 then miter(a, np, n, o)
          elsif t >= len - 0.0001 then miter(b, n, nn, o)
          else [a.x + d[0] * t + n[0] * o, a.y + d[1] * t + n[1] * o]
          end
        end
        (0...cuts.size - 1).each do |c|
          t0 = cuts[c]
          t1 = cuts[c + 1]
          next if t1 - t0 < 0.001.m
          tm = (t0 + t1) / 2
          hole = hs.find { |h| tm > h[0] && tm < h[1] }
          zr = hole ? [[0.0, hole[2]], [hole[3], alto]] : [[0.0, alto]]
          zr = zr.select { |z0, z1| z1 - z0 > 0.001.m }
          cap_s = (inf[:cap_s] && i == 0 && c == 0) ? tapa : 0.0
          cap_e = (inf[:cap_e] && i == nseg - 1 && c == cuts.size - 2) ? tapa : 0.0
          lt0 = t0 + cap_s
          lt1 = t1 - cap_e
          offs.each do |k, o0, o1|
            next if k == :aire
            q = [pt.call(lt0, o0), pt.call(lt1, o0), pt.call(lt1, o1), pt.call(lt0, o1)]
            meshes[k] ||= Geom::PolygonMesh.new
            zr.each { |z0, z1| prism(meshes[k], q, base_z + z0, base_z + z1) }
          end
          [[cap_s, t0, t0 + cap_s], [cap_e, t1 - cap_e, t1]].each do |cap, ta, tb|
            next if cap <= 0
            q = [pt.call(ta, omax), pt.call(tb, omax), pt.call(tb, omin), pt.call(ta, omin)]
            meshes[:placa] ||= Geom::PolygonMesh.new
            zr.each { |z0, z1| prism(meshes[:placa], q, base_z + z0, base_z + z1) }
          end
        end
        # mochetas de placa en los huecos (costados, dintel y alfeizar)
        pth = lambda { |t, o| [a.x + d[0] * t + n[0] * o, a.y + d[1] * t + n[1] * o] }
        hs.each do |h0, h1, zb, zt, c0, c1|
          zt = [zt, alto].min
          next if h1 - h0 < 2 * tapa || zt - zb < 2 * tapa
          meshes[:placa] ||= Geom::PolygonMesh.new
          pm = meshes[:placa]
          [[c0, h0, h0 + tapa], [c1, h1 - tapa, h1]].each do |cf, ta, tb|
            next unless cf
            q = [pth.call(ta, omax), pth.call(tb, omax), pth.call(tb, omin), pth.call(ta, omin)]
            prism(pm, q, base_z + zb, base_z + zt)
          end
          s0 = c0 ? h0 + tapa : h0
          s1 = c1 ? h1 - tapa : h1
          q = [pt.call(s0, omax), pt.call(s1, omax), pt.call(s1, omin), pt.call(s0, omin)]
          prism(pm, q, base_z + zt - tapa, base_z + zt) if zt < alto - 0.001.m
          prism(pm, q, base_z + zb, base_z + zb + tapa) if zb > 0.001.m
        end
      end
      meshes.each do |k, mesh|
        lg = grp.entities.add_group
        lg.name = MAT[k][0].sub('Muro_', '')
        lg.entities.add_faces_from_mesh(mesh, 0, mats[k], mats[k])
      end
      total += 1
    end
    AGLineas.borrar(tmp_w, tmp_l)
    model.commit_operation
    UI.messagebox("Listo: #{total} muros creados, #{nh} huecos abiertos (etiquetas AG - MURO 10CM/20CM/30CM 3D).")
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

MurosAG.run
