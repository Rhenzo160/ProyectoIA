---
name: systematic-debugging
description: Diagnostica bugs de forma metódica (reproducir, aislar, hipótesis, causa raíz, test de regresión). Úsalo ante fallos, errores intermitentes o comportamiento inesperado.
---

# Systematic Debugging

## 1. Reproducir

- Consigue un caso mínimo y determinista. Registra el comando exacto y el error literal.
- Si es intermitente, anota frecuencia, entorno y condiciones (datos, timing, concurrencia).
- No propongas arreglos antes de reproducir. Si no puedes reproducir, dilo y pide el dato que falta.

## 2. Aislar

- Divide el sistema por la mitad: ¿el fallo está antes o después de esta frontera?
- Usa logs, breakpoints, tests dirigidos o bisección de commits. Una variable a la vez.
- Descarta causas con evidencia, no por intuición.

## 3. Formular hipótesis

- Escribe la hipótesis como "X ocurre porque Y".
- Define qué observación la confirmaría y cuál la refutaría.
- Ejecuta el experimento más barato que la ponga a prueba.

## 4. Corregir la causa raíz

- Arregla la causa, no el síntoma. Nada de `try/catch` vacíos, timeouts más largos o `sleep` para tapar el problema.
- Cambio mínimo y localizado; respeta la arquitectura existente.
- Si el arreglo correcto es grande, explica el alcance antes de aplicarlo.

## 5. Verificar

- Añade un test de regresión que falle sin el arreglo.
- Ejecuta la suite relevante y el caso original.
- Revisa si el mismo patrón aparece en otros lugares del código.

## Reporte

- Causa raíz en una frase.
- Evidencia que la confirma.
- Archivos y líneas modificados.
- Cómo verificar manualmente y qué test queda cubriendo el caso.
