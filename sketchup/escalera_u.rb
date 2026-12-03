# Escalera en U AG - dos tramos con rellano al fondo y baranda de barrotes
# Uso: en la etiqueta 'AG - ESCALERA' dibuja, a nivel del suelo terminado:
#   1) el rectangulo cerrado que ocupa la escalera en planta
#   2) una linea desde el centro del rectangulo hasta el lado de entrada/salida
# Los dos tramos arrancan y terminan en ese lado; el rellano queda en el lado opuesto.
# Selecciona todo (rectangulo + linea), pega este script en la Consola Ruby y pulsa
# Enter. Todo se deshace con un solo Ctrl+Z.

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



module EscaleraAG
  # ---- medidas (puedes cambiarlas) ----
  ALTURA     = 2.70.m   # de suelo terminado a suelo terminado (muro 2,50 + losa 0,20)
  ANCHO      = 1.00.m   # ancho de cada tramo
  CONTRA_MAX = 0.175.m  # contrahuella maxima buscada
  HUELLA_MAX = 0.30.m   # huella maxima
  HUELLA_MIN = 0.28.m   # huella minima (CTE vivienda)
  ESP_LOSA   = 0.15.m   # espesor de la losa de la escalera (perpendicular a la pendiente)
  SUBE_POR   = :derecha # primer tramo a la :derecha o :izquierda, mirando desde la entrada
  # baranda (igual que la de terrazas)
  BAR_H      = 0.90.m   # altura sobre la linea de peldanos
  BAR_RET    = 0.05.m   # separacion desde el borde hacia dentro de la escalera
  POST_W     = 0.030.m
  RAIL_W     = 0.030.m
  RAIL_H     = 0.030.m
  BOT_W      = 0.025.m
  BOT_Z      = 0.10.m   # travesano inferior sobre la linea de peldanos
  BAR_W      = 0.015.m
  BAR_STEP   = 0.110.m
  MAX_SPAN   = 1.50.m
  COLOR_ESC  = [196, 192, 184]  # hormigon claro
  COLOR_ALU  = [28, 28, 30]

  def self.mat(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb) unless m.texture
    m
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Escalera AG', true)
    tmp, todas = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?('ESCALERA') && !n.include?('3D') }
    # cada escalera es un grupo de lineas conectadas (rectangulo + linea)
    grupos = []
    vistos = {}
    todas.each do |e0|
      next if vistos[e0]
      comp = []
      pila = [e0]
      until pila.empty?
        e = pila.pop
        next if vistos[e]
        vistos[e] = true
        comp << e
        e.vertices.each { |v| v.edges.each { |x| pila << x unless vistos[x] } }
      end
      grupos << comp
    end
    hechas = []
    avisos = []
    grupos.each do |edges|
    set = {}
    edges.each { |e| set[e] = true }
    deg = lambda { |v| v.edges.count { |x| set[x] } }
    linea = edges.find { |e| deg.call(e.start) == 1 || deg.call(e.end) == 1 }
    unless linea && edges.size >= 5
      avisos << 'Un grupo de lineas no tiene rectangulo + linea al centro; se salto.'
      next
    end
    rect = edges - [linea]
    cen, pe = deg.call(linea.start) == 1 ? [linea.start.position, linea.end.position] : [linea.end.position, linea.start.position]
    # lado de entrada: la arista del rectangulo que toca la linea
    lado = rect.min_by do |e|
      a = e.start.position
      b = e.end.position
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, 0)
      l = d.length
      t = l > 0 ? ((pe.x - a.x) * d.x + (pe.y - a.y) * d.y) / (l * l) : 0
      t = [[t, 0.0].max, 1.0].min
      Math.hypot(pe.x - (a.x + d.x * t), pe.y - (a.y + d.y * t))
    end
    a = lado.start.position
    b = lado.end.position
    eu = [b.x - a.x, b.y - a.y]
    l = Math.hypot(*eu)
    eu = [eu[0] / l, eu[1] / l]
    ev = [-eu[1], eu[0]]
    ev = [-ev[0], -ev[1]] if (cen.x - pe.x) * ev[0] + (cen.y - pe.y) * ev[1] < 0  # hacia dentro
    er = [ev[1], -ev[0]]                                                           # derecha mirando hacia dentro
    pts = rect.flat_map { |e| [e.start.position, e.end.position] }
    vs = pts.map { |p| (p.x - pe.x) * ev[0] + (p.y - pe.y) * ev[1] }
    rs = pts.map { |p| (p.x - pe.x) * er[0] + (p.y - pe.y) * er[1] }
    v0 = vs.min
    fondo = vs.max - v0
    r_min = rs.min
    r_max = rs.max
    ancho_t = r_max - r_min
    z0 = pts.map(&:z).min
    o = [pe.x + ev[0] * v0, pe.y + ev[1] * v0]   # punto del lado de entrada (r medido desde pe)
    if ancho_t < 2 * ANCHO - 0.001.m
      avisos << format('Un rectangulo mide %.2f m de ancho y hacen falta %.2f m para dos tramos; se salto.', ancho_t.to_m, (2 * ANCHO).to_m)
      next
    end
    # ---- peldanos ----
    nt = (ALTURA / CONTRA_MAX).ceil
    nt += 1 if nt.odd?
    n = nt / 2                  # contrahuellas por tramo
    c = ALTURA / nt
    h = [HUELLA_MAX, (fondo - ANCHO) / (n - 1)].min
    run = h * (n - 1)
    rell = fondo - run
    aviso = h < HUELLA_MIN ? format("\nOjo: la huella queda en %.1f cm (menos de %.0f). El rectangulo es corto para esta altura.", h.to_m * 100, HUELLA_MIN.to_m * 100) : ''
    cosa = h / Math.hypot(h, c)
    tc = ESP_LOSA / cosa
    me = mat(model, 'Escalera_Hormigon', COLOR_ESC)
    ma = mat(model, 'Aluminio_Negro', COLOR_ALU)
    tag = model.layers['AG - ESCALERA 3D'] || model.layers.add('AG - ESCALERA 3D')
    ents = model.active_entities
    grp = ents.add_group
    grp.name = 'Escalera U'
    grp.layer = tag
    ge = grp.entities
    w = lambda { |r, v, z| Geom::Point3d.new(o[0] + er[0] * r + ev[0] * v, o[1] + er[1] * r + ev[1] * v, z) }
    r1 = SUBE_POR == :derecha ? [r_max - ANCHO, r_max] : [r_min, r_min + ANCHO]
    r2 = SUBE_POR == :derecha ? [r_min, r_min + ANCHO] : [r_max - ANCHO, r_max]
    # perfil de un tramo en (s, z): s avanza en el sentido de subida
    perfil = lambda do |zb, zfondo, s_min|
      p = [[0.0, zb]]
      n.times do |k|
        p << [k * h, zb + (k + 1) * c]
        p << [(k + 1) * h, zb + (k + 1) * c] if k < n - 1
      end
      p << [(n - 1) * h, zb + n * c - tc]
      sb = (zfondo - zb - c + tc) * h / c
      sb = [sb, s_min].max
      p << [sb, zfondo]
      p << [sb, zb] if sb < 0
      p
    end
    tramo = lambda do |rr, prof, mapv, nombre|
      g = ge.add_group
      g.name = nombre
      pts3 = prof.map { |s, z| w.call(rr[0], mapv.call(s), z) }
      f = g.entities.add_face(pts3)
      f.pushpull(f.normal.dot(Geom::Vector3d.new(er[0], er[1], 0)) > 0 ? ANCHO : -ANCHO)
      g.material = me
    end
    # tramo 1: de la entrada hacia el fondo, desde z0
    tramo.call(r1, perfil.call(z0, z0, 0.0), lambda { |s| s }, 'Tramo 1')
    # rellano
    zr = z0 + n * c
    gr = ge.add_group
    gr.name = 'Rellano'
    fr = gr.entities.add_face([w.call(r_min, run, zr), w.call(r_max, run, zr), w.call(r_max, fondo, zr), w.call(r_min, fondo, zr)])
    fr.reverse! if fr.normal.z < 0
    fr.pushpull(-tc)
    gr.material = me
    # tramo 2: del rellano hacia la entrada, desde zr
    tramo.call(r2, perfil.call(zr, zr - tc, -rell), lambda { |s| run - s }, 'Tramo 2')
    # ---- baranda por el lado del ojo, retirada hacia dentro ----
    ri1 = SUBE_POR == :derecha ? r1[0] + BAR_RET : r1[1] - BAR_RET
    ri2 = SUBE_POR == :derecha ? r2[1] - BAR_RET : r2[0] + BAR_RET
    vr = run + BAR_RET
    camino = [[ri1, 0.0, z0 + c], [ri1, run, zr], [ri1, vr, zr], [ri2, vr, zr], [ri2, run, zr], [ri2, run - h, zr + 2 * c], [ri2, 0.0, z0 + nt * c]]
    # suelo real bajo un punto (para apoyar los montantes)
    suelo = lambda do |r, v|
      t1 = (r - r1.min) * (r - r1.max) <= 0
      if v >= run - 0.001.m then zr
      elsif t1 then z0 + c * ([(v / h).floor, n - 2].min + 1)
      else zr + c * ([((run - v) / h).floor, n - 2].min + 1)
      end
    end
    camino = camino.each_cons(2).select { |p, q| Math.hypot(q[0] - p[0], q[1] - p[1]) > 0.005.m }.map(&:first) + [camino.last]
    gb = ge.add_group
    gb.name = 'Baranda'
    be = gb.entities
    mesh = Geom::PolygonMesh.new
    caja = lambda do |p, q, ancho, dz0, dz1|
      dx = q[0] - p[0]
      dy = q[1] - p[1]
      l2 = Math.hypot(dx, dy)
      return if l2 < 0.001.m
      ux = dx / l2
      uy = dy / l2
      nx = -uy * ancho / 2
      ny = ux * ancho / 2
      cs = [[p[0] + nx, p[1] + ny, p[2]], [q[0] + nx, q[1] + ny, q[2]], [q[0] - nx, q[1] - ny, q[2]], [p[0] - nx, p[1] - ny, p[2]]]
      bot = cs.map { |x, y, z| w.call(x, y, z + dz0) }
      top = cs.map { |x, y, z| w.call(x, y, z + dz1) }
      mesh.add_polygon(bot.reverse)
      mesh.add_polygon(top)
      4.times { |i| j = (i + 1) % 4; mesh.add_polygon([bot[i], bot[j], top[j], top[i]]) }
    end
    # pasamanos y travesano inferior
    camino.each_cons(2) do |p, q|
      caja.call(p, q, RAIL_W, BAR_H - RAIL_H, BAR_H)
      caja.call(p, q, BOT_W, BOT_Z, BOT_Z + BOT_W)
    end
    be.add_faces_from_mesh(mesh, 0, ma, ma)
    # montantes y barrotes (componentes)
    mk = lambda do |name, wd|
      d = model.definitions[name] || model.definitions.add(name)
      if d.entities.length == 0
        hw = wd / 2.0
        f = d.entities.add_face([[-hw, -hw, 0], [hw, -hw, 0], [hw, hw, 0], [-hw, hw, 0]])
        f.reverse! if f.normal.z < 0
        f.pushpull(1.m)
      end
      d
    end
    dpost = mk.call('Escalera_Montante_1m', POST_W)
    dbar = mk.call('Escalera_Barrote_1m', BAR_W)
    poner = lambda do |defn, r, v, za, zb|
      return if zb - za < 0.01.m
      pt = w.call(r, v, za)
      t = Geom::Transformation.axes(pt, Geom::Vector3d.new(er[0], er[1], 0), Geom::Vector3d.new(ev[0], ev[1], 0), Z_AXIS) *
          Geom::Transformation.scaling(1, 1, (zb - za) / 1.m)
      i = be.add_instance(defn, t)
      i.material = ma
    end
    lens = camino.each_cons(2).map { |p, q| Math.hypot(q[0] - p[0], q[1] - p[1]) }
    total = lens.sum
    at = lambda do |s|
      acc = 0.0
      lens.each_with_index do |ln, i|
        if acc + ln >= s || i == lens.size - 1
          t = ln > 0 ? [[(s - acc) / ln, 0.0].max, 1.0].min : 0.0
          p = camino[i]
          q = camino[i + 1]
          return [p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t, p[2] + (q[2] - p[2]) * t]
        end
        acc += ln
      end
      camino.last
    end
    # montantes: en cada quiebre y cada MAX_SPAN como maximo
    keys = [0.0]
    lens.each { |ln| keys << keys.last + ln }
    posts = []
    keys.each_cons(2) do |s0, s1|
      k = ((s1 - s0) / MAX_SPAN).ceil
      k = 1 if k < 1
      k.times { |j| posts << s0 + (s1 - s0) * j / k }
    end
    posts << total
    posts.each do |s|
      x, y, z = at.call(s)
      poner.call(dpost, x, y, suelo.call(x, y), z + BAR_H - RAIL_H)
    end
    nb = (total / BAR_STEP).floor
    (1...nb).each do |j|
      s = total * j / nb
      x, y, z = at.call(s)
      poner.call(dbar, x, y, z + BOT_Z, z + BAR_H - RAIL_H)
    end
    hechas << format("Escalera en U de %d peldanos (%d por tramo): contrahuella %.1f cm, huella %.1f cm, rellano de %.2f m.%s",
                     nt, n, c.to_m * 100, h.to_m * 100, rell.to_m, aviso)
    end
    AGLineas.borrar(tmp)
    if hechas.empty?
      model.abort_operation
      UI.messagebox((['No se creo ninguna escalera. Selecciona el rectangulo y la linea al centro (o el DWG que los contiene).'] + avisos).join("\n"))
      return
    end
    model.commit_operation
    UI.messagebox((["Listo: #{hechas.size} escalera(s)."] + hechas + avisos).join("\n"))
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

EscaleraAG.run
