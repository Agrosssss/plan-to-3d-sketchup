# Puerta corredera interior AG - puerta interior corredera (empotrada en el muro), abierta al 80 %
# Uso: dibuja una linea de 90 cm en el suelo, de un lado al otro del vano, en el eje
# del muro (etiqueta 'AG - PUERTA CORREDERA 90'). EMPIEZA la linea en el lado
# hacia donde se esconde la puerta. Seleccionala(s), pega este script en la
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



module Puerta3AG
  # ---- medidas (puedes cambiarlas) ----
  ANCHO       = 0.90.m   # ancho exterior del marco
  ALTO        = 2.10.m   # alto exterior del marco
  MARCO_ANCHO = 0.05.m   # marco 5 cm (en la cara)
  MARCO_PROF  = 0.10.m   # marco 10 cm (profundidad)
  HOJA_ESP    = 0.04.m   # espesor de la hoja corredera
  APERTURA    = 0.80     # 0 = cerrada, 1 = totalmente abierta
  TIRADOR_Z   = 1.05.m   # altura del tirador
  TIRADOR_X   = 0.05.m   # distancia del tirador al canto de la hoja
  MONTAJE     = :empotrada  # :empotrada (dentro del muro) o :superficie (por delante, con guia)
  COLOR_HOJA  = [244, 243, 239]
  COLOR_MARCO = [244, 243, 239]
  COLOR_METAL = [185, 186, 188]  # acero inox satinado
  COLOR_HUECO = [70, 70, 72]     # fondo del tirador embutido
  ETIQUETA    = 'PUERTA CORREDERA 90'

  def self.material(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb) unless m.texture
    m
  end

  def self.cube(ents, p0, p1, mat, name)
    x0, x1 = [p0[0], p1[0]].minmax
    y0, y1 = [p0[1], p1[1]].minmax
    z0, z1 = [p0[2], p1[2]].minmax
    return nil if (x1 - x0) < 0.0005.m || (y1 - y0) < 0.0005.m || (z1 - z0) < 0.0005.m
    g = ents.add_group
    g.name = name
    f = g.entities.add_face([x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0])
    f.reverse! if f.normal.z < 0
    f.pushpull(z1 - z0)
    g.material = mat
    g
  end

  def self.build_definition(model)
    name = "Puerta_3_corredera_#{MONTAJE}_#{(APERTURA * 100).round}"
    d = model.definitions[name] || model.definitions.add(name)
    d.entities.clear!
    e = d.entities
    hoja_m  = material(model, 'Puerta3_Hoja', COLOR_HOJA)
    marco_m = material(model, 'Puerta3_Marco', COLOR_MARCO)
    metal   = material(model, 'Puerta3_Tirador', COLOR_METAL)
    hueco   = material(model, 'Puerta3_Tirador_fondo', COLOR_HUECO)
    pm = MARCO_PROF / 2.0
    ht = HOJA_ESP / 2.0
    hx0 = MARCO_ANCHO
    hx1 = ANCHO - MARCO_ANCHO
    hz1 = ALTO - MARCO_ANCHO
    lw  = hx1 - hx0                     # ancho de la hoja (80 cm)
    if MONTAJE == :empotrada
      # jamba del lado del cajon partida para que pase la hoja
      cube(e, [0, -pm, 0], [MARCO_ANCHO, -ht - 0.003.m, ALTO], marco_m, 'Jamba_cajon')
      cube(e, [0, ht + 0.003.m, 0], [MARCO_ANCHO, pm, ALTO], marco_m, 'Jamba_cajon')
      cube(e, [ANCHO - MARCO_ANCHO, -pm, 0], [ANCHO, pm, ALTO], marco_m, 'Jamba')
      cube(e, [MARCO_ANCHO, -pm, ALTO - MARCO_ANCHO], [ANCHO - MARCO_ANCHO, pm, ALTO], marco_m, 'Cabecero')
      y0 = -ht
      y1 = ht
      hoja_x0 = hx0 - lw * APERTURA
      hoja_z1 = hz1
    else
      # marco completo y hoja por delante del muro (lado izquierdo de la linea), con guia
      cube(e, [0, -pm, 0], [MARCO_ANCHO, pm, ALTO], marco_m, 'Jamba')
      cube(e, [ANCHO - MARCO_ANCHO, -pm, 0], [ANCHO, pm, ALTO], marco_m, 'Jamba')
      cube(e, [MARCO_ANCHO, -pm, ALTO - MARCO_ANCHO], [ANCHO - MARCO_ANCHO, pm, ALTO], marco_m, 'Cabecero')
      lw = ANCHO + 0.06.m               # en superficie la hoja solapa 3 cm por lado
      y0 = pm + 0.01.m
      y1 = y0 + HOJA_ESP
      hoja_x0 = -0.03.m - lw * APERTURA
      hoja_z1 = ALTO + 0.02.m
      cube(e, [-lw - 0.05.m, y0, ALTO + 0.03.m], [ANCHO + 0.08.m, y1 + 0.01.m, ALTO + 0.09.m], metal, 'Guia')
    end
    hoja_x1 = hoja_x0 + lw
    hoja = e.add_group
    hoja.name = 'Hoja'
    he = hoja.entities
    cube(he, [hoja_x0, y0, 0.01.m], [hoja_x1, y1, hoja_z1], hoja_m, 'Hoja_panel')
    # tirador embutido rectangular en ambas caras, cerca del canto que cierra
    tx = hoja_x1 - TIRADOR_X
    [[y1, 1], [y0, -1]].each do |fy, dir|
      cube(he, [tx - 0.018.m, fy, TIRADOR_Z - 0.09.m], [tx + 0.018.m, fy + dir * 0.002.m, TIRADOR_Z + 0.09.m], metal, 'Tirador_marco')
      cube(he, [tx - 0.011.m, fy + dir * 0.002.m, TIRADOR_Z - 0.075.m], [tx + 0.011.m, fy + dir * 0.0025.m, TIRADOR_Z + 0.075.m], hueco, 'Tirador_fondo')
    end
    # tirador de canto (para sacar la hoja del cajon)
    cube(he, [hoja_x1, -0.008.m + (y0 + y1) / 2.0, TIRADOR_Z - 0.04.m], [hoja_x1 + 0.003.m, 0.008.m + (y0 + y1) / 2.0, TIRADOR_Z + 0.04.m], metal, 'Tirador_canto')
    d
  end

  def self.run
    model = Sketchup.active_model
    edges = AGLineas.segmentos(model.selection.to_a) { |n| n.include?(ETIQUETA) && !n.include?('3D') }
    if edges.empty?
      UI.messagebox('Selecciona las lineas de las puertas correderas primero.')
      return
    end
    model.start_operation('Puerta corredera interior AG', true)
    defn = build_definition(model)
    tag = model.layers['AG - PUERTAS 3D'] || model.layers.add('AG - PUERTAS 3D')
    avisos = []
    edges.each do |a, b, _capa|
      v = Geom::Vector3d.new(b.x - a.x, b.y - a.y, 0)
      next if v.length < 0.01.m
      d = v.normalize
      t = Geom::Transformation.axes(Geom::Point3d.new(a.x, a.y, a.z), d, Z_AXIS * d, Z_AXIS)
      inst = model.active_entities.add_instance(defn, t)
      inst.layer = tag
      avisos << format('%.1f cm', v.length.to_m * 100) if (v.length - ANCHO).abs > 0.01.m
    end
    model.commit_operation
    msg = "Listo: #{edges.size} puerta(s) corredera(s) en la etiqueta AG - PUERTAS 3D."
    msg += "\nOjo: hay lineas que no miden 90 cm (#{avisos.join(', ')}). La puerta se puso igual, desde el inicio de la linea." unless avisos.empty?
    UI.messagebox(msg)
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}")
  end
end

Puerta3AG.run
