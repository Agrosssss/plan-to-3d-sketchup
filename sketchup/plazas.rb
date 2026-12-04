# Plazas AG - pintura y numeracion de plazas de parking
# Uso: dibuja cada plaza como un RECTANGULO cerrado a la cota de su suelo (Elevacion),
# en la etiqueta 'AG - PLAZA'. Las plazas pueden compartir lados.
# El script pinta en blanco los dos lados largos y el fondo (el lado corto mas cercano a
# un muro del parking) y escribe el numero en el suelo, cerca de la entrada.
# Numeracion automatica: por columnas de izquierda a derecha y, en cada columna, de
# arriba abajo. Selecciona las lineas o el DWG importado entero, pega este script en la
# Consola Ruby y pulsa Enter. Todo se deshace con un solo Ctrl+Z.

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


module PlazasAG
  LINEA_W   = 0.10.m   # ancho de la linea pintada
  FUERA     = true     # true: el rectangulo es el espacio libre y la linea se pinta por fuera (plazas separadas por el grosor de la linea)
                       # false: la linea se pinta centrada en el borde (plazas que comparten lado)
  ALTO_TXT  = 0.45.m   # altura de los numeros
  DIST_TXT  = 0.90.m   # distancia del numero a la entrada de la plaza
  SOBRE     = 0.003.m  # la pintura queda 3 mm sobre el suelo
  PRIMERO   = 1        # numero de la primera plaza
  COL_TOL   = 1.50.m   # plazas cuyo centro esta a menos de esto en X son la misma columna
  COLOR     = [245, 245, 242]

  def self.limpio(pts)
    out = []
    n = pts.size
    pts.each_with_index do |p, i|
      a = pts[(i - 1) % n]
      b = pts[(i + 1) % n]
      cz = (p.x - a.x) * (b.y - p.y) - (p.y - a.y) * (b.x - p.x)
      out << p if cz.abs > 1e-6 * (a.distance(p) + p.distance(b))**2
    end
    out
  end

  def self.dist_seg(p, a, b)
    dx = b.x - a.x
    dy = b.y - a.y
    l2 = dx * dx + dy * dy
    t = l2 > 0 ? [[((p[0] - a.x) * dx + (p[1] - a.y) * dy) / l2, 0.0].max, 1.0].min : 0.0
    Math.hypot(p[0] - (a.x + dx * t), p[1] - (a.y + dy * t))
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Plazas AG', true)
    tmp, edges = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?('PLAZA') && !n.include?(' 3D') }
    edges.each { |e| e.find_faces if e.valid? }
    caras = tmp.entities.grep(Sketchup::Face)
    if caras.empty?
      model.abort_operation
      UI.messagebox("Selecciona los rectangulos de las plazas (etiqueta 'AG - PLAZA') o el DWG que los contiene.")
      return
    end
    muros = AGLineas.segmentos(model.active_entities.to_a) { |n| n.include?('MURO') && !n.include?(' 3D') }
    plazas = []
    caras.each do |f|
      c = limpio(f.outer_loop.vertices.map(&:position))
      next unless c.size == 4
      plazas << c
    end
    # numeracion: columnas de izquierda a derecha, cada una de arriba abajo
    cen = lambda { |c| [c.sum(&:x) / 4, c.sum(&:y) / 4] }
    plazas.sort_by! { |c| cen.call(c)[0] }
    cols = []
    plazas.each do |c|
      x = cen.call(c)[0]
      if cols.empty? || (x - cols.last[:x]).abs > COL_TOL
        cols << { x: x, items: [c] }
      else
        cols.last[:items] << c
      end
    end
    orden = cols.flat_map { |col| col[:items].sort_by { |c| -cen.call(c)[1] } }
    mat = model.materials['Pintura_Parking'] || model.materials.add('Pintura_Parking')
    mat.color = Sketchup::Color.new(*COLOR) unless mat.texture
    tag = model.layers['AG - PLAZA 3D'] || model.layers.add('AG - PLAZA 3D')
    grp = model.active_entities.add_group
    grp.name = 'Plazas parking'
    grp.layer = tag
    ge = grp.entities
    pintados = {}
    num = PRIMERO
    orden.each do |c|
      z = c.map(&:z).min + SOBRE
      lados = (0...4).map { |i| [c[i], c[(i + 1) % 4]] }
      largos = lados.sort_by { |a, b| -a.distance(b) }
      lar = largos[0..1]
      cor = largos[2..3]
      cx, cy = cen.call(c)
      # fondo: el lado corto mas cerca de un muro; la entrada es el otro
      dmuro = lambda do |a, b|
        mx = (a.x + b.x) / 2
        my = (a.y + b.y) / 2
        vx = mx - cx
        vy = my - cy
        l = Math.hypot(vx, vy)
        p = [mx + vx / l * 0.6.m, my + vy / l * 0.6.m]
        muros.empty? ? 0.0 : muros.map { |ma, mb, _l| dist_seg(p, ma, mb) }.min
      end
      fondo, entrada = cor.sort_by { |a, b| dmuro.call(a, b) }
      [lar[0], lar[1], fondo].each do |a, b|
        dx = b.x - a.x
        dy = b.y - a.y
        l = Math.hypot(dx, dy)
        nx = -dy / l * LINEA_W / 2
        ny = dx / l * LINEA_W / 2
        if FUERA
          # normal hacia fuera de la plaza: desplaza la linea medio ancho hacia fuera
          s = ((a.x + b.x) / 2 - cx) * nx + ((a.y + b.y) / 2 - cy) * ny > 0 ? 1 : -1
          a = Geom::Point3d.new(a.x + nx * s, a.y + ny * s, a.z)
          b = Geom::Point3d.new(b.x + nx * s, b.y + ny * s, b.z)
        end
        key = [((a.x + b.x) / 2 / 0.02.m).round, ((a.y + b.y) / 2 / 0.02.m).round]
        next if pintados[key]
        pintados[key] = true
        f = ge.add_face([[a.x + nx, a.y + ny, z], [b.x + nx, b.y + ny, z], [b.x - nx, b.y - ny, z], [a.x - nx, a.y - ny, z]])
        next unless f
        f.reverse! if f.normal.z < 0
        f.material = mat
        f.back_material = mat
      end
      # numero cerca de la entrada, leyendose desde la entrada
      ea, eb = entrada
      emx = (ea.x + eb.x) / 2
      emy = (ea.y + eb.y) / 2
      ix = cx - emx
      iy = cy - emy
      il = Math.hypot(ix, iy)
      ix /= il
      iy /= il
      pos = Geom::Point3d.new(emx + ix * DIST_TXT, emy + iy * DIST_TXT, z)
      tg = ge.add_group
      tg.name = "Plaza #{num}"
      tg.entities.add_3d_text(num.to_s, TextAlignCenter, 'Arial', true, false, ALTO_TXT, 0.0, 0.0, true, 0.0)
      bb = tg.bounds
      ctr = Geom::Point3d.new((bb.min.x + bb.max.x) / 2, (bb.min.y + bb.max.y) / 2, 0)
      tg.entities.transform_entities(Geom::Transformation.new(Geom::Vector3d.new(-ctr.x, -ctr.y, 0)), tg.entities.to_a)
      yv = Geom::Vector3d.new(ix, iy, 0)
      xv = Geom::Vector3d.new(iy, -ix, 0)    # derecha mirando hacia dentro de la plaza
      tg.transformation = Geom::Transformation.axes(pos, xv, yv, Z_AXIS)
      tg.material = mat
      num += 1
    end
    AGLineas.borrar(tmp)
    model.commit_operation
    UI.messagebox("Listo: #{orden.size} plazas pintadas y numeradas del #{PRIMERO} al #{num - 1} (etiqueta AG - PLAZA 3D).")
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

PlazasAG.run
