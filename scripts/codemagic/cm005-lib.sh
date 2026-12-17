# CM-005 · Funciones comunes. Se carga con «source». Compatible con Bash 3.2.
# Consola: Codemagic publica en directo todo lo que un paso escribe. Por eso, tras «quiet», la salida normal y la de
# errores van a un archivo privado y solo llegan a la consola los textos fijos de «say» y los archivos ya revisados («show»).
quiet() { exec 3>&1 > "$1" 2>&1; }
say() { echo "$*" >&3; }
show() { # archivo: muestra la copia que pasó la revisión de privacidad; si quedó retenido, solo lo dice
  if [[ -e "$public/$1" ]]; then cat "$public/$1" >&3; elif [[ -e "$out/$1" ]]; then say "$1: retenido por privacidad"; fi; }
# supervise <segundos> <orden…>: ejecuta la orden en su propio grupo de procesos, sin entrada estándar ni acceso a la
# consola. Si supera el presupuesto, detiene el grupo completo y devuelve 124. No cambia tiempos de ninguna prueba.
supervise() {
  local budget="$1" start=$SECONDS next=60 pid _; shift
  set -m; "$@" < /dev/null 3>&- & pid=$!; set +m
  while kill -0 "$pid" 2>/dev/null; do
    if [[ $((SECONDS - start)) -ge $budget ]]; then
      say "DETENIDO: se agotó el presupuesto de ${budget} s"
      kill -TERM -- "-$pid" 2>/dev/null
      for _ in 1 2 3 4 5; do kill -0 "$pid" 2>/dev/null || break; sleep 2; done
      kill -KILL -- "-$pid" 2>/dev/null; wait "$pid" 2>/dev/null
      return 124
    fi
    if [[ $((SECONDS - start)) -ge $next ]]; then say "en curso: $((SECONDS - start)) s de ${budget} s"; next=$((next + 60)); fi
    sleep 2
  done
  wait "$pid"
}
# keep <directorio> <nombre.xcresult>: empaqueta, extrae y compara; imprime el SHA-256. Falla si algo no coincide.
# La copia de comprobación queda en build/, dentro de la máquina desechable: no hace falta borrarla.
keep() {
  local dir="$1" name="$2" copy="build/comprobacion-cm005"
  [[ -n "$(find "$dir/$name" -type f 2>/dev/null | head -1)" ]] || return 1
  mkdir -p "$copy" && [[ ! -e "$copy/$name" ]] || return 1
  COPYFILE_DISABLE=1 tar -czf "$dir/$name.tar.gz" -C "$dir" "$name" && tar -xzf "$dir/$name.tar.gz" -C "$copy" \
    && diff -r "$dir/$name" "$copy/$name" >/dev/null && shasum -a 256 "$dir/$name.tar.gz"
}
