# Rampa AG - rampa de hormigon entre dos cotas
# Uso: en la etiqueta 'AG - RAMPA' dibuja el CONTORNO cerrado de la rampa y una linea
# por su eje desde el lado alto hasta el lado bajo. A esa linea ponle en Propiedades la
# Z inicial (cota de arriba) y la Z final (cota de abajo). La pendiente sale sola.
# Puedes dibujar varias rampas; cada eje se empareja con el contorno que lo contiene.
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


module RampaAG
  ESPESOR = 0.20.m          # espesor de la losa de la rampa (medido en vertical)
  COLOR   = [168, 166, 160] # hormigon

  def self.dentro?(x, y, poly)
    c = false
    j = poly.size - 1
    poly.each_with_index do |pi, i|
      pj = poly[j]
      c = !c if ((pi.y > y) != (pj.y > y)) && (x < (pj.x - pi.x) * (y - pi.y) / (pj.y - pi.y) + pi.x)
      j = i
    end
    c
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Rampa AG', true)
    segs = AGLineas.segmentos(model.selection.to_a) { |n| n.include?('RAMPA') && !n.include?(' 3D') }
    ejes = segs.select { |a, b, _l| (a.z - b.z).abs > 0.01.m }
    planos = segs - ejes
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    AGLineas.partir(planos).each { |a, b, _l| tmp.entities.add_line(a, b) }
    # contornos: caras que SketchUp encuentra con las lineas planas
    tmp.entities.grep(Sketchup::Edge).each { |e| e.find_faces if e.valid? }
    contornos = tmp.entities.grep(Sketchup::Face).map { |f| f.outer_loop.vertices.map(&:position) }
    if ejes.empty? || contornos.empty?
      model.abort_operation
      UI.messagebox("Hace falta el contorno cerrado de la rampa y una linea de eje con Z inicial y Z final distintas (etiqueta 'AG - RAMPA').")
      return
    end
    mat = model.materials['Rampa_Hormigon'] || model.materials.add('Rampa_Hormigon')
    mat.color = Sketchup::Color.new(*COLOR) unless mat.texture
    tag = model.layers['AG - RAMPA 3D'] || model.layers.add('AG - RAMPA 3D')
    hechas = []
    ejes.each do |a, b, _l|
      a, b = b, a if b.z > a.z            # a = lado alto
      mx = (a.x + b.x) / 2
      my = (a.y + b.y) / 2
      cont = contornos.select { |c| dentro?(mx, my, c) }.min_by { |c| c.size }
      next unless cont
      ux = b.x - a.x
      uy = b.y - a.y
      l2 = ux * ux + uy * uy
      next if l2 < 1e-6
      zf = lambda { |p| a.z + ((p.x - a.x) * ux + (p.y - a.y) * uy) / l2 * (b.z - a.z) }
      g = model.active_entities.add_group
      g.name = 'Rampa'
      g.layer = tag
      top = cont.map { |p| Geom::Point3d.new(p.x, p.y, zf.call(p)) }
      bot = top.map { |p| Geom::Point3d.new(p.x, p.y, p.z - ESPESOR) }
      ge = g.entities
      ft = ge.add_face(top)
      ft.reverse! if ft.normal.z < 0
      fb = ge.add_face(bot)
      fb.reverse! if fb.normal.z > 0
      n = top.size
      n.times do |i|
        j = (i + 1) % n
        ge.add_face(top[i], top[j], bot[j], bot[i])
      end
      g.material = mat
      pend = (a.z - b.z) / Math.sqrt(l2) * 100
      hechas << format('Rampa de %.2f a %.2f m (%.1f %%)', a.z.to_m, b.z.to_m, pend)
    end
    AGLineas.borrar(tmp)
    if hechas.empty?
      model.abort_operation
      UI.messagebox('Ninguna linea de eje cae dentro de un contorno de rampa.')
      return
    end
    model.commit_operation
    UI.messagebox((["Listo: #{hechas.size} rampa(s) en la etiqueta AG - RAMPA 3D."] + hechas).join("\n"))
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

RampaAG.run
