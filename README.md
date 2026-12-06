# LIAYO Inventario

Prototipo clicable de la app de inventario para la tienda: resumen de ganancias, ventas con imágenes, productos por libra, kilo, unidad, litro o paquete, precio especial por unidad, historial diario, avisos de stock bajo y respaldo.

Es una página estática (`index.html`), sin compilación. En Vercel: importar el repositorio con el preset "Other" y sin comando de build.

## Datos

- **Modo local** (por defecto): los datos se guardan en el navegador.
- **Modo nube con Supabase**: productos, ventas y fotos se guardan en Supabase y se comparten entre teléfonos que usen la misma cuenta. Funciona sin conexión: los cambios quedan en cola y se envían al volver internet.

### Activar Supabase

1. En Supabase → **SQL Editor** → New query, pega `supabase/schema.sql` y toca **Run**.
2. En **Authentication → Sign In / Providers → Email**, deja Email activado. Si no quieres confirmar el correo al crear la cuenta, desactiva "Confirm email".
3. En **Project Settings → API**, copia **Project URL** y la clave **anon / publishable** en `config.js`.
4. Abre la app en Vercel y toca **Crear cuenta**. La primera cuenta queda como administrador.

La primera vez que una cuenta vacía ingresa, se suben los productos y ventas reales del teléfono (no los de ejemplo). Si la cuenta ya tiene datos, el teléfono descarga los de la nube.

La conexión con Supabase no funciona en la vista previa de Claude (el navegador la bloquea); úsala en el sitio de Vercel.

### Roles

- **Administrador**: hace todo (productos, precios de compra, resumen de ganancias, cuentas, todas las ventas, respaldo) y maneja el equipo en **Respaldo → Equipo**. La primera cuenta creada es admin; puede hacer admin a otras cuentas.
- **Vendedor**: ve el catálogo sin precio de compra, registra ventas y ve solo las ventas de hoy. Menú: Ventas, Historial y Cuenta.
- **Pendiente**: cuenta nueva sin acceso hasta que el administrador la apruebe.

Con Supabase configurado, la app pide ingresar antes de mostrar datos.

### Tablas

- `profiles`: rol de cada cuenta. `set_role(...)` lo cambia (solo el administrador).
- `products`: un registro por producto (stock, precio de venta, precio de compra, mínimo, foto). Solo el administrador accede a la tabla; el vendedor usa la vista `catalogo`, sin precio de compra.
- `sales`: una fila por venta, con el vendedor que la hizo; `items` guarda los productos y sus líneas de precio, con el costo del momento. El vendedor usa la vista `ventas_hoy`, sin costos.
- `register_sale(...)`: registra la venta y descuenta el stock en un solo paso; toma el costo desde la tabla y, si la misma venta llega dos veces, no descuenta de nuevo.
- Bucket `fotos`: fotos de productos; solo el administrador las sube.

## APK de Android

La APK envuelve esta misma app con [Capacitor](https://capacitorjs.com) (carpeta `android/`). Dentro de la APK los avisos de stock bajo usan las notificaciones de Android y "Descargar copia" abre el menú de compartir del teléfono.

- Se compila sola en GitHub (**Actions → APK de Android**) cada vez que cambia la app en `main`, o a mano con **Run workflow**.
- Cada compilación publica `LIAYO.apk` en **Releases**. Ábrelo desde el teléfono para descargar e instalar.
- Firma: la clave va en los secretos del repositorio `LIAYO_KEYSTORE_BASE64`, `LIAYO_KEYSTORE_PASSWORD` y `LIAYO_KEY_ALIAS`. Sin ellos se arma una APK de prueba con firma temporal.
- Ícono, ícono de notificación y pantalla de inicio se generan desde `icons/icon-512.png` (ya están en `android/app/src/main/res`).
