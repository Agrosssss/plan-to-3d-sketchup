# Ventanas AG - carpinteria de aluminio negro a partir de lineas
# Uso: dibuja la linea de cada ventana en el plano del vidrio, a la altura del
# ANTEPECHO (o del suelo si llega abajo). Cada quiebre o division de la linea es
# un montante. Etiquetas:
#   'AG - VENT FIJA'       -> vidrio fijo
#   'AG - VENT CORREDERA'  -> 2 hojas correderas por tramo, cerradas
#   'AG - VENT ABATIBLE'   -> 1 hoja abatible por tramo
#   'AG - VENT BATIENTE'   -> 1 hoja con eje abajo que se abre por arriba hacia dentro
# Seleccionalas (puedes mezclar tipos), pega este script en la Consola Ruby y
# pulsa Enter. Todo se deshace con un solo Ctrl+Z.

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



module VentanasAG
  VENT_H      = 2.10.m   # altura del dintel sobre el suelo de la planta
  MARCO_W     = 0.050.m  # marco perimetral: ancho visto
  MARCO_D     = 0.070.m  # marco perimetral: profundidad (fija, abatible, batiente)
  MARCO_D_C   = 0.100.m  # marco perimetral: profundidad (corredera, doble carril)
  EMBUTIDO    = 0.050.m  # corredera: el marco baja 5 cm dentro de la losa
  MONT_W      = 0.050.m  # montante intermedio: ancho visto
  HOJA_W      = 0.050.m  # perfil de hoja: ancho visto
  SOLAPE      = 0.050.m  # cruce de las dos hojas correderas
  VIDRIO_T    = 0.024.m  # espesor del vidrio (doble acristalamiento)
  MANILLA_Z   = 1.10.m   # altura de las manillas sobre el suelo
  INCLINACION = 10       # grados que se abre la batiente hacia dentro (0 = cerrada)
  COLOR_ALU   = [28, 28, 30]
  COLOR_VID   = [178, 198, 204]
  ALPHA_VID   = 0.25

  TIPOS = { 'VENT FIJA' => :fija, 'VENT CORREDERA' => :corredera, 'VENT ABATIBLE' => :abatible, 'VENT BATIENTE' => :batiente }

  def self.tipo_de(e)
    n = e.layer.name.upcase
    return nil if n.include?(' 3D')
    TIPOS.each { |k, v| return v if n.include?(k) }
    nil
  end

  def self.material(model, name, rgb, alpha = 1.0)
    m = model.materials[name] || model.materials.add(name)
    unless m.texture
      m.color = Sketchup::Color.new(*rgb)
      m.alpha = alpha
    end
    m
  end

  def self.dir2(a, b)
    dx = b.x - a.x
    dy = b.y - a.y
    l = Math.sqrt(dx * dx + dy * dy)
    l > 0 ? [dx / l, dy / l] : [1.0, 0.0]
  end

  def self.left(d)
    [-d[1], d[0]]
  end

  def self.dot(a, b)
    a[0] * b[0] + a[1] * b[1]
  end

  # prisma vertical de un poligono 2D (lista de [x, y]) entre z0 y z1
  def self.poly_prism(mesh, q, z0, z1, xf3 = nil)
    area = 0.0
    q.each_with_index { |p, i| r = q[(i + 1) % q.size]; area += p[0] * r[1] - r[0] * p[1] }
    return if area.abs < 1e-6
    q = q.reverse if area < 0
    mk = lambda { |p, z| xf3 ? xf3.call(p, z) : Geom::Point3d.new(p[0], p[1], z) }
    bot = q.map { |p| mk.call(p, z0) }
    top = q.map { |p| mk.call(p, z1) }
    mesh.add_polygon(bot.reverse)
    mesh.add_polygon(top)
    q.size.times { |i| j = (i + 1) % q.size; mesh.add_polygon([bot[i], bot[j], top[j], top[i]]) }
  end

  # caja en el sistema del tramo: t a lo largo de d, y a lo largo de n, z absoluto.
  # t0 y t1 pueden ser numeros o funciones de y (para los extremos en inglete)
  def self.box(mesh, o, d, n, t0, t1, y0, y1, z0, z1, xf = nil)
    return if (y1 - y0).abs < 0.0005.m || (z1 - z0).abs < 0.0005.m
    tv = lambda { |t, y| t.respond_to?(:call) ? t.call(y) : t }
    return if tv.call(t1, (y0 + y1) / 2.0) - tv.call(t0, (y0 + y1) / 2.0) < 0.0005.m
    q = [[tv.call(t0, y0), y0], [tv.call(t1, y0), y0], [tv.call(t1, y1), y1], [tv.call(t0, y1), y1]]
    xf3 = lambda do |p, z|
      t, y = p
      t, y, z = xf.call(t, y, z) if xf
      Geom::Point3d.new(o[0] + d[0] * t + n[0] * y, o[1] + d[1] * t + n[1] * y, z)
    end
    # q esta en (t, y); el sentido (t, y) coincide con (d, n), asi que el area local sirve
    poly_prism(mesh, q, z0, z1, xf3)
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

  def self.run
    model = Sketchup.active_model
    model.start_operation('Ventanas AG', true)
    # cada tipo de ventana en su propio grupo temporal, para que no se mezclen
    tmps = []
    edges = []
    TIPOS.keys.each do |k|
      t, es = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?(k) && !n.include?(' 3D') }
      tmps << t
      edges.concat(es)
    end
    if edges.empty?
      model.abort_operation
      UI.messagebox("Selecciona lineas en 'AG - VENT FIJA', 'AG - VENT CORREDERA', 'AG - VENT ABATIBLE' o 'AG - VENT BATIENTE' (o el DWG que las contiene).")
      return
    end
    alu = material(model, 'Aluminio_Negro', COLOR_ALU)
    vid = material(model, 'Ventana_Vidrio', COLOR_VID, ALPHA_VID)
    tag = model.layers['AG - VENTANAS 3D'] || model.layers.add('AG - VENTANAS 3D')
    parent = model.active_entities
    # lineas de muro de todo el contexto (sueltas o dentro del DWG): suelo y lado interior
    mseg = AGLineas.segmentos(model.active_entities.to_a) { |n| n.include?('MURO') && !n.include?(' 3D') }
    # contorno de la losa (AG - LOSA ...) convertido en caras: lo que cae dentro es interior
    tl, _le = AGLineas.recoger(model, model.active_entities.to_a) { |n| n.include?('LOSA') && !n.include?(' 3D') }
    tmps << tl
    tl.entities.grep(Sketchup::Edge).each { |e| e.find_faces if e.valid? }
    caras_losa = tl.entities.grep(Sketchup::Face)
    ok_pt = [Sketchup::Face::PointInside, Sketchup::Face::PointOnEdge, Sketchup::Face::PointOnVertex]
    dentro_losa = lambda do |x, y, z|
      pt = Geom::Point3d.new(x, y, z)
      caras_losa.any? do |f|
        pp = pt.project_to_plane(f.plane)
        (pp.z - z).abs < 0.30.m && ok_pt.include?(f.classify_point(pp))
      end
    end
    # suelo: la cota de muro mas alta que no supere la linea, entre los muros cercanos (40 m)
    suelo_de = lambda do |p|
      zs = mseg.select { |a, b, _l| Math.hypot((a.x + b.x) / 2 - p.x, (a.y + b.y) / 2 - p.y) < 40.m }
               .map { |a, b, _l| [a.z, b.z].min }.select { |z| z <= p.z + 0.01.m }
      zs.empty? ? 0.0 : zs.max
    end
    # lado interior: el que cae dentro del contorno del muro de 30; si no, hacia el centro de los muros cercanos
    interior = lambda do |mx, my, n, z|
      pin = dentro_losa.call(mx + n[0] * 0.30.m, my + n[1] * 0.30.m, z)
      pout = dentro_losa.call(mx - n[0] * 0.30.m, my - n[1] * 0.30.m, z)
      return 1.0 if pin && !pout
      return -1.0 if pout && !pin
      # sin losa: hacia el centro de los muros cercanos (misma planta, 15 m)
      cerca = mseg.select { |a, b, _l| Math.hypot((a.x + b.x) / 2 - mx, (a.y + b.y) / 2 - my) < 15.m }
      return 1.0 if cerca.empty?
      cx = cerca.sum { |a, b, _l| (a.x + b.x) / 2 } / cerca.size
      cy = cerca.sum { |a, b, _l| (a.y + b.y) / 2 } / cerca.size
      dp = (mx + n[0] - cx)**2 + (my + n[1] - cy)**2
      dm = (mx - n[0] - cx)**2 + (my - n[1] - cy)**2
      dp < dm ? 1.0 : -1.0
    end
    total = 0
    avisos = 0
    edges.group_by { |e| tipo_de(e) }.each do |tipo, es|
      chains(es).each do |raw|
        next if raw.size < 2
        closed = raw.first.distance(raw.last) < 0.001.m
        pts = closed ? raw[0..-2] : raw
        z0 = raw.map(&:z).min
        suelo = suelo_de.call(raw.min_by(&:z))
        zh = suelo + VENT_H
        if zh - z0 < 0.30.m
          avisos += 1
          next
        end
        ma = Geom::PolygonMesh.new
        mv = Geom::PolygonMesh.new
        fd = (tipo == :corredera ? MARCO_D_C : MARCO_D) / 2.0
        mw = MARCO_W
        zf = tipo == :corredera ? z0 - EMBUTIDO : z0
        np_ = pts.size
        nseg = closed ? np_ : np_ - 1
        seg = (0...nseg).map do |i|
          a = pts[i]
          b = pts[(i + 1) % np_]
          { a: a, b: b, d: dir2(a, b), len: Math.sqrt((b.x - a.x)**2 + (b.y - a.y)**2) }
        end
        seg.each { |s| s[:n] = left(s[:d]) }
        # vertices interiores: factor de inglete y montante en esquina
        h = MONT_W / 2.0
        kst = Array.new(nseg)  # inglete al inicio de cada tramo
        ken = Array.new(nseg)  # inglete al final de cada tramo
        (0...np_).each do |vi|
          ip = vi - 1
          inn = vi
          next if !closed && (vi == 0 || vi == np_ - 1)
          sp = seg[ip % nseg]
          sn = seg[inn % nseg]
          den = 1.0 + dot(sp[:n], sn[:n])
          next if den < 0.05
          kst[inn % nseg] = dot(sp[:n], sn[:d]) / den
          ken[ip % nseg] = dot(sn[:n], sp[:d]) / den
          v = pts[vi]
          mpt = lambda do |y|
            [v.x + y * (sp[:n][0] + sn[:n][0]) / den, v.y + y * (sp[:n][1] + sn[:n][1]) / den]
          end
          mf = mpt.call(fd)
          mb = mpt.call(-fd)
          hexa = [[mf[0] - sp[:d][0] * h, mf[1] - sp[:d][1] * h], mf, [mf[0] + sn[:d][0] * h, mf[1] + sn[:d][1] * h],
                  [mb[0] + sn[:d][0] * h, mb[1] + sn[:d][1] * h], mb, [mb[0] - sp[:d][0] * h, mb[1] - sp[:d][1] * h]]
          poly_prism(ma, hexa, zf, zh)
        end
        seg.each_with_index do |s, i|
          o = [s[:a].x, s[:a].y]
          d = s[:d]
          n = s[:n]
          len = s[:len]
          ks = kst[i]
          ke = ken[i]
          # limites del marco (en inglete) y del hueco libre entre montantes
          r0 = ks ? lambda { |y| y * ks } : 0.0
          r1 = ke ? lambda { |y| len + y * ke } : len
          ta = ks ? lambda { |y| h + y * ks } : mw
          tb = ke ? lambda { |y| len - h + y * ke } : len - mw
          tv = lambda { |t, y| t.respond_to?(:call) ? t.call(y) : t }
          next if tv.call(tb, 0.0) - tv.call(ta, 0.0) < 0.05.m
          # jambas en los extremos libres
          box(ma, o, d, n, 0.0, mw, -fd, fd, zf, zh) unless ks
          box(ma, o, d, n, len - mw, len, -fd, fd, zf, zh) unless ke
          # travesanos inferior y superior del marco, en inglete
          box(ma, o, d, n, r0, r1, -fd, fd, zf, zf + mw)
          box(ma, o, d, n, r0, r1, -fd, fd, zh - mw, zh)
          za = zf + mw
          zb = zh - mw
          vt = VIDRIO_T / 2.0
          plus = lambda { |t, dt| t.respond_to?(:call) ? lambda { |y| t.call(y) + dt } : t + dt }
          # lado interior (hacia el centro del edificio)
          mx = (s[:a].x + s[:b].x) / 2.0
          my = (s[:a].y + s[:b].y) / 2.0
          si = interior.call(mx, my, n, s[:a].z)
          zm = [[suelo + MANILLA_Z, za + 0.10.m].max, zb - 0.10.m].min
          case tipo
          when :fija
            box(mv, o, d, n, ta, tb, -vt, vt, za, zb)
          when :corredera
            lw = (tv.call(tb, 0.0) - tv.call(ta, 0.0) + SOLAPE) / 2.0
            ta0 = tv.call(ta, 0.0)
            tb0 = tv.call(tb, 0.0)
            [[ta, ta0 + lw, -0.035.m, -0.010.m], [tb0 - lw, tb, 0.010.m, 0.035.m]].each do |h0, h1, y0, y1|
              box(ma, o, d, n, h0, plus.call(h0, HOJA_W), y0, y1, za, zb)
              box(ma, o, d, n, plus.call(h1, -HOJA_W), h1, y0, y1, za, zb)
              box(ma, o, d, n, plus.call(h0, HOJA_W), plus.call(h1, -HOJA_W), y0, y1, za, za + HOJA_W)
              box(ma, o, d, n, plus.call(h0, HOJA_W), plus.call(h1, -HOJA_W), y0, y1, zb - HOJA_W, zb)
              ym = (y0 + y1) / 2.0
              box(mv, o, d, n, plus.call(h0, HOJA_W), plus.call(h1, -HOJA_W), ym - 0.004.m, ym + 0.004.m, za + HOJA_W, zb - HOJA_W)
            end
          when :abatible, :batiente
            hd = 0.030.m
            xf = nil
            if tipo == :batiente && INCLINACION != 0
              th = INCLINACION * Math::PI / 180.0
              zr = za
              xf = lambda do |t, y, z|
                [t, y * Math.cos(th) + si * (z - zr) * Math.sin(th), zr + (z - zr) * Math.cos(th) - si * y * Math.sin(th)]
              end
            end
            box(ma, o, d, n, ta, plus.call(ta, HOJA_W), -hd, hd, za, zb, xf)
            box(ma, o, d, n, plus.call(tb, -HOJA_W), tb, -hd, hd, za, zb, xf)
            box(ma, o, d, n, plus.call(ta, HOJA_W), plus.call(tb, -HOJA_W), -hd, hd, za, za + HOJA_W, xf)
            box(ma, o, d, n, plus.call(ta, HOJA_W), plus.call(tb, -HOJA_W), -hd, hd, zb - HOJA_W, zb, xf)
            box(mv, o, d, n, plus.call(ta, HOJA_W), plus.call(tb, -HOJA_W), -vt, vt, za + HOJA_W, zb - HOJA_W, xf)
            # manilla en el perfil lateral de cierre (abatible: ambas caras; batiente: cara interior)
            tm = tv.call(tb, 0.0) - HOJA_W / 2.0
            caras = tipo == :batiente ? [si] : [1.0, -1.0]
            caras.each do |sg|
              y0, y1 = sg > 0 ? [hd, hd + 0.035.m] : [-hd - 0.035.m, -hd]
              box(ma, o, d, n, tm - 0.010.m, tm + 0.010.m, y0, y1, zm - 0.06.m, zm + 0.06.m, xf)
            end
          end
        end
        grp = parent.add_group
        grp.name = "Ventana #{tipo}"
        grp.layer = tag
        ga = grp.entities.add_group
        ga.name = 'Aluminio'
        ga.entities.add_faces_from_mesh(ma, 0, alu, alu)
        if mv.count_polygons > 0
          gv = grp.entities.add_group
          gv.name = 'Vidrio'
          gv.entities.add_faces_from_mesh(mv, 0, vid, vid)
        end
        total += 1
      end
    end
    AGLineas.borrar(tmps)
    model.commit_operation
    msg = "Listo: #{total} ventanas en la etiqueta AG - VENTANAS 3D (dintel a #{(VENT_H.to_m * 100).round} cm del suelo de su planta)."
    msg += "\nOjo: #{avisos} linea(s) estaban casi a la altura del dintel y se saltaron." if avisos > 0
    UI.messagebox(msg)
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

VentanasAG.run
