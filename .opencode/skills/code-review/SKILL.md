---
name: code-review
description: Revisa cambios de código con checklist priorizado por severidad. Úsalo al pedir review de un diff, PR, commit o archivo antes de integrarlo.
---

# Code Review

## Proceso

1. Identifica el alcance real: `git diff`, `git diff --staged` o el commit/PR indicado. Si no se indica nada, revisa los cambios sin commitear.
2. Lee el contexto necesario (función completa, llamadas, tipos) antes de opinar. No revises líneas aisladas.
3. Clasifica cada hallazgo por severidad: **bloqueante**, **importante**, **menor**.
4. Cita siempre `archivo:línea` y propón la corrección concreta.

## Checklist

**Corrección**
- ¿Cumple el comportamiento pedido? ¿Rompe contratos públicos?
- Casos límite: vacío, null/undefined, límites numéricos, concurrencia, reintentos.
- Manejo de errores: no se tragan excepciones; mensajes accionables.

**Seguridad**
- Entradas no confiables validadas; sin inyección (SQL, comandos, rutas).
- Sin secretos ni credenciales en código o logs.
- Permisos y autorización comprobados en el servidor, no solo en UI.

**Rendimiento**
- Sin trabajo innecesario en bucles o por request (N+1, I/O repetido).
- Sin bloqueos en rutas calientes; complejidad razonable.

**Mantenibilidad**
- Sigue las convenciones y patrones ya presentes en el repo.
- Sin duplicación evitable ni abstracciones prematuras.
- Nombres claros; sin código muerto ni comentarios obsoletos.

**Tests**
- El cambio incluye tests del comportamiento nuevo o del bug corregido.
- Los tests fallarían si se revierte el cambio.

## Salida

- Primero un veredicto: aprobar, aprobar con cambios menores o solicitar cambios.
- Luego los hallazgos ordenados por severidad, cada uno con ubicación, problema e impacto.
- Al final, lo que está bien (breve) y los riesgos no verificados.
- No inventes problemas: si no hay hallazgos, dilo. No comentes estilo que ya cubre el formateador.
