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
4. Abre la app (en Vercel), ve a **Respaldo → Nube**, crea la cuenta e ingresa.

La primera vez que una cuenta vacía ingresa, se suben los productos y ventas reales del teléfono (no los de ejemplo). Si la cuenta ya tiene datos, el teléfono descarga los de la nube.

La conexión con Supabase no funciona en la vista previa de Claude (el navegador la bloquea); úsala en el sitio de Vercel.

### Tablas

- `products`: un registro por producto (stock, precio de venta, precio de compra, mínimo, foto).
- `sales`: una fila por venta; `items` guarda los productos y sus líneas de precio, con el costo del momento.
- `register_sale(...)`: registra la venta y descuenta el stock en un solo paso; si la misma venta llega dos veces, no descuenta de nuevo.
- Bucket `fotos`: fotos de productos, cada cuenta en su propia carpeta.
