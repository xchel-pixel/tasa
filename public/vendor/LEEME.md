# Dependencias de las herramientas de asesor

Servidas desde Tasa (sin CDN) con versión fija. Cada archivo se bajó de cdnjs y se comprobó contra el SRI (sha512) que publica cdnjs el 27-nov-2026.

| Archivo | Versión | Origen |
|---|---|---|
| `jspdf-2.5.1/jspdf.umd.min.js` | jsPDF 2.5.1 | cdnjs `jspdf/2.5.1` |
| `qrious-4.0.2/qrious.min.js` | QRious 4.0.2 | cdnjs `qrious/4.0.2` |
| `pdfjs-3.11.174/pdf.min.js` y `pdf.worker.min.js` | pdf.js 3.11.174 | cdnjs `pdf.js/3.11.174` |
| `manrope/*.woff2` | Manrope (Google Fonts v23) | latín y latín extendido |
| `tesseract-5.1.1/tesseract.min.js` y `worker.min.js` | Tesseract.js 5.1.1 | npm `tesseract.js@5.1.1` (`dist/`) |
| `tesseract-core-5.1.1/tesseract-core-lstm.wasm.js` y `tesseract-core-simd-lstm.wasm.js` | tesseract.js-core 5.1.1 | npm `tesseract.js-core@5.1.1` |
| `tesseract-spa-1.0.0/4.0.0_best_int/spa.traineddata.gz` | datos de español 4.0.0 best_int | npm `@tesseract.js-data/spa@1.0.0` |

Para actualizar: bajar la nueva versión a una carpeta nueva con su número, comprobar el SRI y cambiar la ruta en `lib/herramientas-asesor/preparar.ts`.

## Tesseract (lectura de INE del contrato, fase 3)

Bajado el 30-nov-2026 con `npm pack`. Cada paquete se comprobó contra la huella `integrity` (sha512) que publica el registro de npm, y de ahí se tomaron solo estos archivos. El contrato no los carga con la página: se bajan al tocar "Leer INE".

| Paquete | sha512 del paquete (npm) |
|---|---|
| `tesseract.js@5.1.1` | `lzVl/Ar3P3zhpUT31NjqeCo1f+D5+YfpZ5J62eo2S14QNVOmHBTtbchHm/YAbOOOzCegFnKf4B3Qih9LuldcYQ==` |
| `tesseract.js-core@5.1.1` | `KX3bYSU5iGcO1XJa+QGPbi+Zjo2qq6eBhNjSGR5E5q0JtzkoipJKOUQD7ph8kFyteCEfEQ0maWLu8MCXtvX5uQ==` |
| `@tesseract.js-data/spa@1.0.0` | `9Ln+QKq/TNu4Hy4aOp5b4nXo9U0C6IqJMzNDpAJZe/fNtz6jXG9G/hQgR/Irxj+RGf0M7Xy1MNx1yl4wQUIfeg==` |

Huella de cada archivo servido (sha384):

| Archivo | sha384 |
|---|---|
| `tesseract-5.1.1/tesseract.min.js` | `GJqSu7vueQ9qN0E9yLPb3Wtpd7OrgK8KmYzC8T1IysG1bcvxvIO4qtYR/D3A991F` |
| `tesseract-5.1.1/worker.min.js` | `zxn+VqofFzXpH99dUb3fa4ywoSBQJPy6/6oEaJHPlblZXr53a0g1Jl6720vgSzB7` |
| `tesseract-core-5.1.1/tesseract-core-lstm.wasm.js` | `EKWY5JDwphQoyxhvYU7eaCcyQ0EdV6fZK3L2vzfZcv2ichRdNd6pSnyWPNv6fMuR` |
| `tesseract-core-5.1.1/tesseract-core-simd-lstm.wasm.js` | `YM1G+zaWYy9VSRP2C101LCgzh7n3Hqb6OEm9qDoZYgCADsni3nnECskC3WialQB7` |
| `tesseract-spa-1.0.0/4.0.0_best_int/spa.traineddata.gz` | `Nl4jdTJ+7q91SQ8A0WIp4FNRfAIM+qWog1iRVJLOqw/E60ZqpbG/wrAmg7Ye4pix` |
