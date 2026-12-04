;;; AGLAYERS - crea las capas de lineas que leen los scripts de SketchUp
;;; Uso: carga este archivo con APPLOAD (o anadelo al "Conjunto de inicio" para
;;; tenerlo siempre) y escribe AGLAYERS en la linea de comandos.
;;; Crea las capas que falten y, si ya existen, les pone el color correcto.
;;; Todas quedan como NO TRAZABLES (no salen en los planos impresos).

(defun ag:capa (nombre color / ent dat)
  (if (setq ent (tblobjname "LAYER" nombre))
    (progn
      ;; ya existe: actualizar color y desactivar el trazado
      (setq dat (entget ent))
      (setq dat (subst (cons 62 color) (assoc 62 dat) dat))
      (if (assoc 290 dat)
        (setq dat (subst (cons 290 0) (assoc 290 dat) dat))
        (setq dat (append dat (list (cons 290 0))))
      )
      (entmod dat)
      "actualizada"
    )
    (progn
      (entmake
        (list
          '(0 . "LAYER")
          '(100 . "AcDbSymbolTableRecord")
          '(100 . "AcDbLayerTableRecord")
          (cons 2 nombre)
          '(70 . 0)
          (cons 62 color)
          '(6 . "Continuous")
          '(290 . 0)
        )
      )
      "creada"
    )
  )
)

(defun c:AGLAYERS (/ capas n estado)
  (setq capas
    '(
      ;; puertas (verdes)
      ("AG - PUERTA ABATIBLE 90 INT" 3)
      ("AG - PUERTA ABATIBLE ACCESO" 94)
      ("AG - PUERTA CORREDERA 90 INT" 112)
      ;; ventanas (cian / azules)
      ("AG - VENT FIJA" 4)
      ("AG - VENT CORREDERA" 140)
      ("AG - VENT ABATIBLE" 150)
      ("AG - VENT BATIENTE" 170)
      ;; muros (rojo / naranjas)
      ("AG - MURO 10CM" 1)
      ("AG - MURO 20CM" 20)
      ("AG - MURO 30CM" 30)
      ;; barandas, escalera y losa
      ("AG - BARANDA" 6)
      ("AG - ESCALERA" 2)
      ("AG - LOSA 20CM" 200)
      ("AG - CELOSIA" 40)
      ("AG - MURO PARKING" 10)
      ("AG - RAMPA" 50)
      ("AG - PLAZA" 130)
    )
  )
  (setq n 0)
  (foreach c capas
    (setq estado (ag:capa (car c) (cadr c)))
    (setq n (1+ n))
    (princ (strcat "\n  " (car c) "  (" estado ")"))
  )
  (princ (strcat "\nAGLAYERS: " (itoa n) " capas AG listas, todas no trazables."))
  (princ)
)

(princ "\nAGLAYERS cargado. Escribe AGLAYERS para crear las capas.")
(princ)
