sync_push  <- function(dry = FALSE) system(paste("scripts/targets_sync.sh push",  if (dry) "--dry"))
sync_pull  <- function(dry = FALSE) system(paste("scripts/targets_sync.sh pull",  if (dry) "--dry"))
sync_status<- function()            system("scripts/targets_sync.sh status --dry")
run_remote <- function(expr = "tar_make()", branch = "main") {
  cmd <- sprintf("ssh %s@%s 'cd %s && git pull origin %s && R -e \"%s\"'",
                 Sys.getenv("REMOTE_USER","dhidalgo"), "office", "~/projects/mbta_communities_shiny_app", branch, expr)
  system(cmd)
}
