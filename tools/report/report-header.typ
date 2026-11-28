// Added to every PDF report made by "hibu report" (include-in-header in report.yml).

// Tables: a smaller type, and a table wider than the page is scaled down to fit instead of
// running off the edge. A very wide table becomes hard to read; show fewer columns in the
// notebook (the full table belongs in the results folder).
#show table: set text(size: 8pt)
#show table: it => layout(size => {
  let w = measure(it).width
  if w > size.width {
    scale(x: size.width / w * 100%, y: size.width / w * 100%, reflow: true, it)
  } else { it }
})
