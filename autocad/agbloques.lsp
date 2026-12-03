;;; AGBLOQUES - agrupa las lineas de cada capa AG de una planta en su propio bloque
;;; Asi, al importar el DWG en SketchUp, cada capa llega como un componente aparte
;;; y sus lineas no se mezclan con las de otras capas.
;;; Uso: carga este archivo con APPLOAD (o en el Conjunto de inicio), escribe
;;; AGBLOQUES, escribe el nombre de la planta (p. ej. P1) y selecciona con una
;;; ventana todo lo de esa planta. Repite por cada planta.
;;; Los bloques se llaman "P1 - AG - MURO 10CM", etc., con punto base 0,0,0, asi que
;;; las lineas no se mueven. Los objetos de otras capas no se tocan.

(defun ag:limpia (dat / out)
  ;; quita los codigos que no se pueden copiar con entmake
  (foreach g dat
    (if (not (member (car g) '(-1 5 330 360 102 410)))
      (setq out (cons g out))
    )
  )
  (reverse out)
)

(defun ag:nombre-libre (base / n nom)
  (setq nom base n 1)
  (while (tblsearch "BLOCK" nom)
    (setq n (1+ n))
    (setq nom (strcat base " (" (itoa n) ")"))
  )
  nom
)

(defun c:AGBLOQUES (/ planta ss i e dat capa capas lst nom nb nobj tipo)
  (setq planta (getstring T "\nNombre de la planta (p. ej. P1): "))
  (if (= planta "") (setq planta "PLANTA"))
  (princ "\nSelecciona todo lo de esa planta (solo se usan las capas AG - ...): ")
  (setq ss (ssget '((8 . "AG - *"))))
  (if (null ss)
    (princ "\nNo hay objetos en capas AG en la seleccion.")
    (progn
      ;; agrupar las entidades por capa
      (setq i 0 capas nil)
      (repeat (sslength ss)
        (setq e (ssname ss i) i (1+ i))
        (setq dat (entget e) tipo (cdr (assoc 0 dat)) capa (cdr (assoc 8 dat)))
        (if (member tipo '("LINE" "LWPOLYLINE" "ARC" "CIRCLE" "SPLINE" "ELLIPSE"))
          (if (setq lst (assoc capa capas))
            (setq capas (subst (cons capa (cons e (cdr lst))) lst capas))
            (setq capas (cons (list capa e) capas))
          )
        )
      )
      (setq nb 0 nobj 0)
      (foreach c capas
        (setq nom (ag:nombre-libre (strcat planta " - " (car c))))
        ;; definicion del bloque, con punto base en el origen
        (entmake (list '(0 . "BLOCK") (cons 2 nom) '(70 . 0) '(10 0.0 0.0 0.0)))
        (foreach ent (reverse (cdr c))
          (entmake (ag:limpia (entget ent)))
          (setq nobj (1+ nobj))
        )
        (entmake '((0 . "ENDBLK")))
        ;; borrar los originales e insertar el bloque en 0,0 en la misma capa
        (foreach ent (cdr c) (entdel ent))
        (entmake (list '(0 . "INSERT") (cons 2 nom) (cons 8 (car c))
                       '(10 0.0 0.0 0.0) '(41 . 1.0) '(42 . 1.0) '(43 . 1.0) '(50 . 0.0)))
        (setq nb (1+ nb))
        (princ (strcat "\n  " nom "  (" (itoa (length (cdr c))) " objetos)"))
      )
      (princ (strcat "\nAGBLOQUES: " (itoa nb) " bloques creados para " planta " con " (itoa nobj) " objetos."))
    )
  )
  (princ)
)

;;; AGSOLTAR - deshace AGBLOQUES: explota los bloques AG de lo que selecciones (o de
;;; todo el dibujo si pulsas Enter sin seleccionar) y borra sus definiciones.
;;; Las lineas vuelven a quedar sueltas, en su capa y en su sitio.
(defun c:AGSOLTAR (/ ss i e dat nom n)
  (princ "\nSelecciona los bloques AG a soltar (Enter = todos los del dibujo): ")
  (setq ss (ssget '((0 . "INSERT") (2 . "* - AG - *"))))
  (if (null ss) (setq ss (ssget "_X" '((0 . "INSERT") (2 . "* - AG - *")))))
  (if (null ss)
    (princ "\nNo hay bloques AG en el dibujo.")
    (progn
      (setq i 0 n 0)
      (repeat (sslength ss)
        (setq e (ssname ss i) i (1+ i))
        (command "_.EXPLODE" e)
        (setq n (1+ n))
      )
      ;; borrar las definiciones que quedaron sin uso
      (command "_.-PURGE" "_B" "* - AG - *" "_N")
      (princ (strcat "\nAGSOLTAR: " (itoa n) " bloques AG soltados. Las lineas quedaron en sus capas."))
    )
  )
  (princ)
)

(princ "\nAGBLOQUES y AGSOLTAR cargados. AGBLOQUES agrupa una planta; AGSOLTAR la deshace.")
(princ)
