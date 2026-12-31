# Portainer

The app manages Portainer and every environment in it: **Docker**, **Docker Swarm**, **Podman** and **Kubernetes**, whether Portainer reaches them directly, through its agent or through an edge agent. It was tested against Portainer 2.45, Community Edition.

<div class="screens" markdown>
<figure markdown>
![Environments](screenshots/portainer_home_light.png){ .only-light }
![Environments, dark](screenshots/portainer_home_dark.png){ .only-dark }
</figure>
<figure markdown>
![A Docker host](screenshots/portainer_docker_light.png){ .only-light }
![A Docker host, dark](screenshots/portainer_docker_dark.png){ .only-dark }
</figure>
<figure markdown>
![A cluster](screenshots/portainer_kube_light.png){ .only-light }
![A cluster, dark](screenshots/portainer_kube_dark.png){ .only-dark }
</figure>
</div>

## Docker and Podman

- **Stacks:** write or load a Compose file, take one from git or from a template, change it, redeploy, stop, start, move, duplicate and remove. Stacks made outside Portainer are listed too.
- **Containers:** create, change every setting, duplicate, make again with the newest image, rename, limit, start, stop, pause, kill and remove. Logs, live figures, processes, a terminal, and the files inside.
- **Images:** pull, build from a Dockerfile, an archive or an address, name, push, save to the phone, import and clean up.
- **Volumes:** local, NFS and SMB, with the files in them. **Networks** of every kind, with IPv4 and IPv6.
- **App templates and your own templates.**
- **The host:** its figures, devices, files and events.

When a container has volumes without a name, the app asks before it removes them: databases often keep their data in one.

## Swarm

Services with all their settings, scaling, rolling back and webhooks, the copies of each service and their logs, configs, secrets, the machines with their labels, and what may run where.

## Kubernetes

- **Apps:** from a form, YAML, a Helm chart, git, an address or a template. Scale, restart, go back to an earlier version, publish, and set limits and rules for more pods when busy.
- **Pods** with logs and a terminal, **jobs** and **cron jobs**.
- **Helm:** install, change, go back, and compare two versions line by line.
- **Services, ingresses, config maps, secrets, volume claims, volumes and storage classes.**
- **Namespaces** with limits, registries and who may use them, **nodes** with drain and cordon, access rules and events.
- **YAML** of any object, to read and change.
- **kubectl shell** and a **kubeconfig** for your computer.

## Portainer itself

Users, teams and who may use what, registries, environments with groups and tags, git sources, edge stacks, jobs and groups, authentication with LDAP and OAuth, the certificate, settings, activity, and backup and restore.

## Editions

Pages of the paid Business Edition aren't in the app. It was built and tested with the free Community Edition.
