{{/*
Valeur pour l'environnement courant : map { dev: x, qualif: y } ou valeur unique.
Entrée : dict "value" <valeur> "env" <env>
*/}}
{{- define "gba.byEnv" -}}
{{- if kindIs "map" .value }}{{ get .value .env }}{{ else }}{{ .value }}{{ end -}}
{{- end -}}

{{/* "true" si l'application est déployée dans l'environnement courant : type
     gateway (image fournie par la plateforme), ou tag non vide
     pour cet environnement. Un composant tout juste ajouté à helm.yaml (tag
     vide tant que la CI n'a pas construit son image et que Kargo ne l'a pas
     promu) est ignoré au lieu de faire échouer le rendu de tout le projet.
     Entrée : dict "app" <app> "env" <env> */}}
{{- define "gba.deployed" -}}
{{- if or (eq .app.type "gateway") (include "gba.byEnv" (dict "value" .app.tag "env" .env)) }}true{{ end -}}
{{- end -}}

{{/* Labels communs. Entrée : dict "app" <app> "root" $ */}}
{{- define "gba.labels" -}}
{{ include "gba.selectorLabels" . }}
app.kubernetes.io/part-of: {{ .root.Values.project }}
env: {{ .root.Values.env }}
tier: {{ .app.type }}
{{- end -}}

{{/* Labels de sélection (immuables sur un Deployment) */}}
{{- define "gba.selectorLabels" -}}
app.kubernetes.io/name: {{ .app.name }}
{{- end -}}

{{/* Ressources du conteneur : applications[].resources (helm.yaml), sinon
     resourcesByType.<type>. Vide si aucun des deux. Entrée : dict "app" <app> "root" $ */}}
{{- define "gba.resources" -}}
{{- $def := index (.root.Values.resourcesByType | default dict) (.app.type | default "") | default dict }}
{{- with (.app.resources | default $def) }}
{{- toYaml . }}
{{- end }}
{{- end -}}

{{/* Host d'un frontend : ingress.host, sinon <application>.<project>.<env>.<domain>.
     Entrée : dict "app" <app> "root" $ */}}
{{- define "gba.frontHost" -}}
{{- $v := .root.Values }}
{{- (.app.ingress | default dict).host | default (printf "%s.%s.%s.%s" .app.name $v.project $v.env $v.domain) }}
{{- end -}}

{{/* Secret TLS du projet (wildcard *.<project>.<env>.<domain>). Entrée : $ */}}
{{- define "gba.tlsSecret" -}}
{{ .Values.project }}-tls
{{- end -}}


{{/* Arguments Traefik activant les plugins du pod gateway : ceux du catalogue
     gatewayPlugins (values.yaml) utilisés par au moins un middleware de
     gatewayConfig (http.middlewares.<middleware>.plugin.<plugin>, ex.
     plugin.jwt). Un plugin non utilisé n'est ni déclaré ni téléchargé.
     Vide sans gateway.yaml ou sans plugin utilisé. Entrée : $ */}}
{{- define "gba.gatewayPluginArgs" -}}
{{- $cfg := dict }}
{{- if .Values.gatewayConfig }}
{{- $cfg = tpl .Values.gatewayConfig (dict "project" .Values.project "env" .Values.env "domain" .Values.domain) | fromYaml }}
{{- end }}
{{- $middlewares := dig "http" "middlewares" dict $cfg }}
{{- with .Values.gatewayPlugins }}
{{- range $nom, $p := . }}
{{- $utilise := false }}
{{- range $mw := $middlewares }}
{{- if and (kindIs "map" $mw) (kindIs "map" $mw.plugin) (hasKey $mw.plugin $nom) }}
{{- $utilise = true }}
{{- end }}
{{- end }}
{{- if $utilise }}
- --experimental.plugins.{{ $nom }}.modulename={{ required (printf "gatewayPlugins.%s.moduleName requis" $nom) $p.moduleName }}
- --experimental.plugins.{{ $nom }}.version={{ required (printf "gatewayPlugins.%s.version requis" $nom) $p.version }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/* Cluster PostgreSQL du namespace (un par projet et environnement) */}}
{{- define "gba.dbCluster" -}}
app-db
{{- end -}}

{{/* Nom de la base d'une application, vide si pas de base. Entrée : <app> */}}
{{- define "gba.dbName" -}}
{{- if kindIs "map" .database }}
{{- required (printf "%s : database.name requis (ou database: true)" .name) .database.name }}
{{- else if .database }}
{{- .name | replace "-" "_" }}
{{- end }}
{{- end -}}

{{/* Variables de connexion à la base. Les URL réutilisent les variables
     précédentes ($(VAR) : syntaxe Kubernetes). Entrée : dict "db" <base> */}}
{{- define "gba.dbEnv" -}}
- name: PGHOST
  value: {{ include "gba.dbCluster" . }}-rw
- name: PGPORT
  value: "5432"
- name: PGDATABASE
  value: {{ .db }}
- name: PGUSER
  valueFrom:
    secretKeyRef:
      name: {{ include "gba.dbCluster" . }}-app
      key: username
- name: PGPASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "gba.dbCluster" . }}-app
      key: password
# Node.js (Prisma, Sequelize, Knex...), Django (dj-database-url)
- name: DATABASE_URL
  value: postgresql://$(PGUSER):$(PGPASSWORD)@$(PGHOST):$(PGPORT)/$(PGDATABASE)
# Spring Boot
- name: SPRING_DATASOURCE_URL
  value: jdbc:postgresql://$(PGHOST):$(PGPORT)/$(PGDATABASE)
- name: SPRING_DATASOURCE_USERNAME
  value: $(PGUSER)
- name: SPRING_DATASOURCE_PASSWORD
  value: $(PGPASSWORD)
{{- end -}}
