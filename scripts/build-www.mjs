// Copia la app web (la misma que está en Vercel) a www/, que es lo que va dentro de la APK.
import { rmSync, mkdirSync, cpSync } from "node:fs";
rmSync("www", { recursive: true, force: true });
mkdirSync("www");
for (const f of ["index.html", "config.js", "icons", "vendor"]) cpSync(f, "www/" + f, { recursive: true });
console.log("www listo");
