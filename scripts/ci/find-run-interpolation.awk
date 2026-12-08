# Imprime las líneas de órdenes de shell («run:» de una línea o bloques «run: |»)
# de un workflow de GitHub Actions. Se usa para impedir expresiones ${{ … }} en el shell.
/^ *(- )?run: *[|>]/ { blk = 1; ind = match($0, /[^ ]/); next }
blk {
  if ($0 ~ /^ *$/) next
  if (match($0, /[^ ]/) <= ind) blk = 0
}
/^ *(- )?run:/ || blk { print FILENAME ":" FNR ": " $0 }
