# Puerta abatible interior AG - puerta interior abatible con marco y manilla
# Uso: dibuja una linea en el suelo, de un lado al otro del vano, en el eje
# del muro (etiqueta 'AG - PUERTA ABATIBLE 90 INT'). EMPIEZA la linea en el lado de las bisagras.
# Seleccionala(s), pega este script en la Consola Ruby y pulsa Enter.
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



module Puerta1AG
  # ---- medidas (puedes cambiarlas) ----
  ANCHO       = 0.90.m   # ancho exterior del marco
  ALTO        = 2.10.m   # alto exterior del marco
  MARCO_ANCHO = 0.05.m   # marco 5 cm (en la cara)
  MARCO_PROF  = 0.10.m   # marco 10 cm (profundidad)
  HOJA_ESP    = 0.05.m   # espesor de la hoja
  MANILLA_Z   = 1.05.m   # altura de la manilla
  MANILLA_X   = 0.06.m   # distancia de la manilla al canto de la hoja
  ABRE_HACIA  = :izquierda  # :izquierda o :derecha, mirando desde el inicio de la linea
  APERTURA_GRADOS = 90      # 0 = cerrada, 90 = abierta en angulo recto
  BISAGRAS_Z  = [0.20.m, 1.00.m, 1.80.m]  # altura de la base de cada bisagra (10 cm de alto)
  COLOR_HOJA  = [244, 243, 239]  # blanco (cambia el material Puerta1_Hoja por madera si quieres)
  COLOR_MARCO = [244, 243, 239]
  COLOR_METAL = [185, 186, 188]  # acero inox satinado

  def self.material(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb) unless m.texture
    m
  end

  # caja alineada a ejes, de p0 a p1 (esquinas opuestas)
  def self.cube(ents, p0, p1, mat, name)
    x0, x1 = [p0[0], p1[0]].minmax
    y0, y1 = [p0[1], p1[1]].minmax
    z0, z1 = [p0[2], p1[2]].minmax
    g = ents.add_group
    g.name = name
    f = g.entities.add_face([x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0])
    f.reverse! if f.normal.z < 0
    f.pushpull(z1 - z0)
    g.material = mat
    g
  end

  def self.cyl(ents, center, normal, r, len, mat, name, segs = 16)
    g = ents.add_group
    g.name = name
    edges = g.entities.add_circle(center, normal, r, segs)
    f = g.entities.add_face(edges)
    f.reverse! if f.normal.dot(normal) < 0
    f.pushpull(len)
    g.material = mat
    g
  end

  def self.build_definition(model, side)
    name = "Puerta_1_#{side}"
    d = model.definitions[name] || model.definitions.add(name)
    d.entities.clear!
    e = d.entities
    hoja_m  = material(model, 'Puerta1_Hoja', COLOR_HOJA)
    marco_m = material(model, 'Puerta1_Marco', COLOR_MARCO)
    metal   = material(model, 'Puerta1_Manilla', COLOR_METAL)
    s  = side == :izquierda ? 1 : -1   # lado hacia donde abre (+Y local = izquierda)
    pm = MARCO_PROF / 2.0
    # marco: dos jambas y cabecero, centrado en el eje del muro
    cube(e, [0, -pm, 0], [MARCO_ANCHO, pm, ALTO], marco_m, 'Jamba')
    cube(e, [ANCHO - MARCO_ANCHO, -pm, 0], [ANCHO, pm, ALTO], marco_m, 'Jamba')
    cube(e, [MARCO_ANCHO, -pm, ALTO - MARCO_ANCHO], [ANCHO - MARCO_ANCHO, pm, ALTO], marco_m, 'Cabecero')
    # hoja: enrasada con la cara del marco del lado hacia donde abre
    hx0 = MARCO_ANCHO
    hx1 = ANCHO - MARCO_ANCHO
    hz1 = ALTO - MARCO_ANCHO
    yf  = s * pm               # cara exterior (lado de apertura)
    yb  = s * (pm - HOJA_ESP)  # cara interior
    hoja = e.add_group
    hoja.name = 'Hoja'
    he = hoja.entities
    cube(he, [hx0, yb, 0.005.m], [hx1, yf, hz1], hoja_m, 'Hoja_panel')
    # manillas a ambos lados (palanca hacia las bisagras)
    mx = hx1 - MANILLA_X
    [[yf, s], [yb, -s]].each do |face_y, dir|
      n = Geom::Vector3d.new(0, dir, 0)
      cyl(he, Geom::Point3d.new(mx, face_y, MANILLA_Z), n, 0.026.m, 0.008.m, metal, 'Roseta')
      cyl(he, Geom::Point3d.new(mx, face_y, MANILLA_Z), n, 0.009.m, 0.064.m, metal, 'Cuello')
      y_l = face_y + dir * 0.055.m
      cyl(he, Geom::Point3d.new(mx + 0.009.m, y_l, MANILLA_Z), Geom::Vector3d.new(-1, 0, 0),
          0.009.m, 0.13.m, metal, 'Palanca')
    end
    # bisagras: 3 canutos en el eje de giro (no giran con la hoja)
    BISAGRAS_Z.each do |bz|
      cyl(e, Geom::Point3d.new(hx0, yf, bz), Z_AXIS, 0.008.m, 0.10.m, metal, 'Bisagra', 12)
    end
    # abrir la hoja girando sobre el canto de las bisagras
    if APERTURA_GRADOS != 0
      eje = Geom::Point3d.new(hx0, yf, 0)
      hoja.transform!(Geom::Transformation.rotation(eje, Z_AXIS, s * APERTURA_GRADOS.degrees))
    end
    d
  end

  # puertas a partir de los segmentos: una linea larga es el vano; si en un extremo
  # tiene pegada una linea corta (la "marca"), ese extremo es la bisagra y la marca
  # apunta hacia donde abre la hoja. Sin marca: bisagra al inicio y ABRE_HACIA.
  def self.puertas_de(segs)
    tol = 0.002.m
    len = lambda { |s| Math.hypot(s[1].x - s[0].x, s[1].y - s[0].y) }
    largos = segs.select { |s| len.call(s) >= 0.40.m }
    cortos = segs - largos
    out = []
    largos.each do |a, b, _l|
      marca = nil
      bis = nil
      cortos.each do |c|
        [a, b].each do |p|
          q = [c[0], c[1]].find { |x| x.distance(p) < tol }
          next unless q
          otro = q.equal?(c[0]) ? c[1] : c[0]
          marca = otro
          bis = p
        end
        break if marca
      end
      if marca
        lat = bis.equal?(a) ? b : a
        cz = (lat.x - bis.x) * (marca.y - bis.y) - (lat.y - bis.y) * (marca.x - bis.x)
        out << [bis, lat, cz > 0 ? :izquierda : :derecha]
      else
        out << [a, b, ABRE_HACIA]
      end
    end
    out
  end

  def self.run
    model = Sketchup.active_model
    edges = AGLineas.segmentos(model.selection.to_a) { |n| n.include?('PUERTA ABATIBLE 90') && !n.include?('3D') }
    if edges.empty?
      # sin lineas seleccionadas: solo actualiza las puertas que ya existen
      model.start_operation('Actualizar Puerta 1', true)
      n = 0
      [:izquierda, :derecha].each do |side|
        next unless model.definitions["Puerta_1_#{side}"]
        build_definition(model, side)
        n += model.definitions["Puerta_1_#{side}"].instances.size
      end
      model.commit_operation
      UI.messagebox(n > 0 ? "Actualizadas #{n} puertas existentes (apertura #{APERTURA_GRADOS} grados)." : 'Selecciona las lineas de las puertas primero.')
      return
    end
    model.start_operation('Puerta abatible interior AG', true)
    defs = {}
    puertas = puertas_de(edges)
    tag = model.layers['AG - PUERTAS 3D'] || model.layers.add('AG - PUERTAS 3D')
    avisos = []
    puertas.each do |a, b, lado|
      defn = (defs[lado] ||= build_definition(model, lado))
      v = Geom::Vector3d.new(b.x - a.x, b.y - a.y, 0)
      next if v.length < 0.01.m
      d = v.normalize
      t = Geom::Transformation.axes(Geom::Point3d.new(a.x, a.y, a.z), d, Z_AXIS * d, Z_AXIS)
      inst = model.active_entities.add_instance(defn, t)
      inst.layer = tag
      dl = (v.length - ANCHO).abs
      avisos << format('%.1f cm', v.length.to_m * 100) if dl > 0.01.m
    end
    model.commit_operation
    msg = "Listo: #{puertas.size} puerta(s) en la etiqueta AG - PUERTAS 3D."
    msg += "\nOjo: hay lineas que no miden 90 cm (#{avisos.join(', ')}). La puerta se puso igual, desde el inicio de la linea." unless avisos.empty?
    UI.messagebox(msg)
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}")
  end
end

Puerta1AG.run
