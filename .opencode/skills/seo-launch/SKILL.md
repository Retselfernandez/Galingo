---
name: seo-launch
description: Audita e implementa SEO técnico On-Page, generación de sitemap/robots.txt, metadatos Open Graph y optimización de metadatos de repositorio en GitHub.
---

## Estándares de ejecución

1. **SEO Técnico On-Page (`index.html`):**
   - `<title>` descriptivo (50-60 caracteres) con palabras clave principales (ej. "Galingo – App gratuita para aprender gallego (CELGA 1 / A1-A2)").
   - `<meta name="description">` persuasiva (140-155 caracteres).
   - Etiqueta `<link rel="canonical" href="...">` apuntando a la URL de producción en GitHub Pages.
   - Etiquetas Open Graph (`og:title`, `og:description`, `og:url`, `og:type`, `og:image`) y Twitter Cards.
   - Datos estructurados JSON-LD (`SoftwareApplication`) con nombre, categoría educativa, sistemas operativos y precio gratuito.
   - Jerarquía semántica estricta: un único `<h1>` claro y encabezados `<h2>` descriptivos con texto indexable real (evitar webs vacías dependientes solo de JS).

2. **Archivos de rastreo en la raíz pública:**
   - `robots.txt` permitiendo `User-agent: *` y declarando la ruta absoluta del `Sitemap:`.
   - `sitemap.xml` válido siguiendo el protocolo sitemaps.org con `<loc>`, `<lastmod>` (fecha actual) y `<priority>1.0</priority>`.

3. **Optimización de Repositorio (vía MCP `github`):**
   - Configurar `homepage` con la URL de GitHub Pages.
   - Añadir `topics` relevantes en minúsculas y separados por guiones.
   - Revisar `README.md` para asegurar enlaces visibles a la web, insignias de plataforma y descripción orientada a búsqueda.
