---
name: test-driven-development
description: Implementa cambios guiados por tests (rojo-verde-refactor). Úsalo al crear funcionalidad, corregir un bug con test de regresión o refactorizar código con cobertura.
---

# Test-Driven Development

## Ciclo obligatorio

1. **Rojo**: escribe un test que falle por la razón correcta. Ejecútalo y confirma el fallo.
2. **Verde**: implementa el mínimo cambio que lo haga pasar. Nada de código "por si acaso".
3. **Refactor**: limpia sin cambiar comportamiento, con los tests en verde.
4. Repite con el siguiente comportamiento.

## Reglas

- No escribas código de producción sin un test que lo justifique.
- Un test = un comportamiento observable. Nombre del test = comportamiento esperado.
- Antes de crear tests, detecta el runner y las convenciones del proyecto (`package.json`, `pyproject.toml`, `pom.xml`, etc.) y usa ese, no uno nuevo.
- Reutiliza fixtures, helpers y factories existentes. No dupliques setup.
- Prueba caminos felices, errores y casos límite (vacío, null, límites, concurrencia si aplica).
- Nada de mocks de lo que estás probando; mockea solo fronteras externas (red, reloj, filesystem, terceros).
- Un test que no puede fallar no sirve: verifica que falla al revertir el cambio.

## Verificación final

- Ejecuta la suite completa, no solo los tests nuevos.
- Reporta: comando ejecutado, tests añadidos, resultado y cualquier test omitido con su motivo.
- Si un test existente falla por el cambio, no lo borres ni lo silencies sin explicar por qué era incorrecto.
