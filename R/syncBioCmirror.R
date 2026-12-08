.MIRROR_INDEX_FILES <- c("PACKAGES", "PACKAGES.gz", "PACKAGES.rds")

## Package file extension by repository type
.PKG_EXT <- c(
    source = "tar.gz",
    win.binary = "zip",
    `mac.binary.big-sur-x86_64` = "tgz",
    `mac.binary.big-sur-arm64` = "tgz"
)

#' Create or update a Bioconductor mirror from the package repositories
#'
#' @description `syncBioCmirror()` builds and refreshes a local copy of the
#'   Bioconductor package repositories by reading each repository's `PACKAGES`
#'   index and downloading the package files it lists. It replaces the
#'   `rsync`-based mirroring procedure: Bioconductor package files are now
#'   served from cloud storage, which has no `rsync` endpoint and is not laid
#'   out as a browsable file tree, but every repository still serves standard
#'   CRAN-style `PACKAGES` indices over HTTPS.
#'
#' @details The local tree mirrors the URL layout of
#'   <https://bioconductor.org>, e.g.,
#'   `destdir/packages/3.22/bioc/src/contrib/PACKAGES`, so that serving
#'   `destdir` over HTTP(S) gives a valid `BioC_mirror`, i.e.,
#'   `options(BioC_mirror = "https://<host>/<path-to-destdir>")`. Use
#'   [checkBioCmirror()] and [BioCmirrorStats()] to validate the result.
#'
#'   For each repository and package type, the function:
#'
#'   1. downloads the upstream `PACKAGES`, `PACKAGES.gz`, and `PACKAGES.rds`
#'      files into a staging directory;
#'   2. downloads only the package files that are missing locally or whose
#'      MD5 checksum differs from the `MD5sum` field in the index (binary
#'      indices without an `MD5sum` field are compared by file name only,
#'      which includes the package version);
#'   3. verifies the MD5 checksum of each new download, when available;
#'   4. installs the new index files only after all package files listed in
#'      the index are present, so the mirror never advertises a package file
#'      it does not have; and
#'   5. optionally removes package files no longer listed in the index
#'      (`prune = TRUE`).
#'
#'   Repeated runs are incremental and are suitable for a `cron` job, e.g.,
#'
#'   ```
#'   Rscript -e 'BioCmirrors::syncBioCmirror("/srv/bioc", repoType = "BioCsoft")'
#'   ```
#'
#'   The annotation (`BioCann`) and experiment data (`BioCexp`) repositories
#'   are large (hundreds of gigabytes); check disk space before including them.
#'
#' @param destdir `character(1)` The root directory of the local mirror. It is
#'   created if it does not exist.
#'
#' @param version `character()` or `package_version` One or more Bioconductor
#'   versions to mirror, e.g., `c("3.22", "3.23")`.
#'
#' @param repoType `character()` One or more Bioconductor repositories to
#'   mirror; any of `BioCsoft`, `BioCann`, `BioCexp`, `BioCworkflows`, and
#'   `BioCbooks`. Defaults to all of them.
#'
#' @param type `character()` One or more package types to mirror; any of
#'   `source` (default), `win.binary`, `mac.binary.big-sur-x86_64`, and
#'   `mac.binary.big-sur-arm64`.
#'
#' @param source `character(1)` The URL of the canonical Bioconductor site from
#'   which to mirror (default <https://bioconductor.org>).
#'
#' @param prune `logical(1)` Whether to delete local package files that are no
#'   longer listed in the upstream index (default `TRUE`).
#'
#' @param dryRun `logical(1)` If `TRUE`, report what would be downloaded and
#'   removed without changing `destdir` (default `FALSE`).
#'
#' @param chunkSize `integer(1)` The number of package files to download
#'   concurrently (default `20L`).
#'
#' @param verbose `logical(1)` Whether to report progress (default `TRUE`).
#'
#' @returns A `tibble`, invisibly, with one row per repository and package
#'   type, and columns:
#'   * `version`: The Bioconductor version
#'   * `repoType`: The repository, e.g., `BioCsoft`
#'   * `type`: The package type, e.g., `source`
#'   * `path`: The repository path relative to `destdir`
#'   * `n_index`: The number of packages listed in the upstream index; `NA`
#'     if the index could not be downloaded
#'   * `n_download`: The number of package files downloaded (or, with
#'     `dryRun = TRUE`, to be downloaded)
#'   * `n_failed`: The number of package files that failed to download or
#'     failed the MD5 check
#'   * `n_removed`: The number of package files removed (or to be removed)
#'   * `updated`: Whether the local index files were updated
#'
#' @seealso [checkBioCmirror()], [BioCmirrorStats()]
#'
#' @examplesIf interactive()
#' destdir <- file.path(tempdir(), "bioc-mirror")
#' ## report what a first sync of the software repository would download
#' syncBioCmirror(destdir, repoType = "BioCsoft", dryRun = TRUE)
#' ## mirror the (small) books repository
#' res <- syncBioCmirror(destdir, repoType = "BioCbooks")
#' res
#' @export
syncBioCmirror <- function(
    destdir,
    version = BiocManager::version(),
    repoType =
        c("BioCsoft", "BioCann", "BioCexp", "BioCworkflows", "BioCbooks"),
    type = "source",
    source = "https://bioconductor.org",
    prune = TRUE,
    dryRun = FALSE,
    chunkSize = 20L,
    verbose = TRUE
) {
    stopifnot(
        is.character(destdir), length(destdir) == 1L, !is.na(destdir),
        is.character(source), length(source) == 1L,
        is.logical(prune), length(prune) == 1L, !is.na(prune),
        is.logical(dryRun), length(dryRun) == 1L, !is.na(dryRun),
        is.numeric(chunkSize), length(chunkSize) == 1L, chunkSize >= 1
    )
    repoType <- match.arg(repoType, several.ok = TRUE)
    type <- match.arg(type, names(.PKG_EXT), several.ok = TRUE)
    version <- as.character(version)
    source <- sub("/+$", "", source)

    rversions <- if (all(type == "source"))
        character()
    else
        .r_version_for_bioc(version)

    grid <- expand.grid(
        version = version, repoType = repoType, type = type,
        stringsAsFactors = FALSE
    )
    results <- lapply(seq_len(nrow(grid)), function(i) {
        row <- grid[i, ]
        path <- .mirror_contrib_path(
            row$version, row$repoType, row$type, rversions[row$version]
        )
        if (verbose)
            message("syncing ", path)
        res <- .sync_contrib(
            from = paste(source, path, sep = "/"),
            to = file.path(destdir, path),
            ext = .PKG_EXT[[row$type]],
            prune = prune,
            dryRun = dryRun,
            chunkSize = as.integer(chunkSize),
            verbose = verbose
        )
        data.frame(row, path = path, res)
    })
    results <- tibble::as_tibble(do.call(rbind, results))
    invisible(results)
}

## Path of a repository's 'contrib' directory relative to the site root,
## e.g., packages/3.22/bioc/src/contrib
.mirror_contrib_path <- function(version, repoType, type, rversion) {
    repo <- repo_short_names[
        repo_short_names[["repo.name"]] == repoType, "url.name"
    ]
    contrib <- switch(
        type,
        source = "src/contrib",
        win.binary = file.path("bin/windows/contrib", rversion),
        `mac.binary.big-sur-x86_64` =
            file.path("bin/macosx/big-sur-x86_64/contrib", rversion),
        `mac.binary.big-sur-arm64` =
            file.path("bin/macosx/big-sur-arm64/contrib", rversion)
    )
    paste("packages", version, repo, contrib, sep = "/")
}

## R version(s) used to build binaries for the Bioconductor version(s).
## TODO: replace with an exported BiocManager accessor once available.
.r_version_for_bioc <- function(version) {
    map <- BiocManager:::.version_map()
    ## the devel version can also appear as 'future' with the next R version
    map <- map[map[["BiocStatus"]] != "future", ]
    rversion <- as.character(map[["R"]])
    names(rversion) <- as.character(map[["Bioc"]])
    missing <- setdiff(version, names(rversion))
    if (length(missing))
        stop(
            "no R version found for Bioconductor version(s): ",
            paste(missing, collapse = ", ")
        )
    rversion[version]
}

## Synchronize one 'contrib' directory from its upstream URL
.sync_contrib <- function(from, to, ext, prune, dryRun, chunkSize, verbose) {
    result <- data.frame(
        n_index = NA_integer_, n_download = 0L, n_failed = 0L,
        n_removed = 0L, updated = FALSE
    )

    ## 1. stage the upstream index files
    staging <- tempfile("PACKAGES")
    dir.create(staging)
    on.exit(unlink(staging, recursive = TRUE), add = TRUE)
    staged <- .download(
        paste(from, .MIRROR_INDEX_FILES, sep = "/"),
        file.path(staging, .MIRROR_INDEX_FILES)
    )
    if (!staged[["PACKAGES"]]) {
        warning("could not download ", from, "/PACKAGES; skipping",
            call. = FALSE)
        return(result)
    }
    db <- read.dcf(
        file.path(staging, "PACKAGES"), fields = c("Package", "Version", "MD5sum")
    )
    files <- if (nrow(db))
        paste0(db[, "Package"], "_", db[, "Version"], ".", ext)
    else
        character()
    md5 <- db[, "MD5sum"]
    names(md5) <- files
    result$n_index <- length(files)

    ## 2. find package files that are missing or differ from the index
    local <- file.path(to, files)
    stale <- !file.exists(local)
    check <- !stale & !is.na(md5)
    if (any(check))
        stale[check] <- unname(tools::md5sum(local[check])) != md5[check]
    todo <- files[stale]
    result$n_download <- length(todo)

    pattern <- paste0("_.*\\.", gsub(".", "\\.", ext, fixed = TRUE), "$")
    existing <- if (dir.exists(to)) list.files(to, pattern = pattern) else
        character()
    obsolete <- if (prune) setdiff(existing, files) else character()

    if (verbose)
        message(
            "  ", length(files), " packages in index; ",
            length(todo), " to download; ",
            length(obsolete), " to remove"
        )
    if (dryRun) {
        result$n_removed <- length(obsolete)
        return(result)
    }

    ## 3. download into place via temporary names; verify checksums
    dir.create(to, recursive = TRUE, showWarnings = FALSE)
    chunks <- split(todo, ceiling(seq_along(todo) / chunkSize))
    failed <- character()
    for (chunk in chunks) {
        part <- file.path(to, paste0(".", chunk, ".part"))
        ok <- .download(paste(from, chunk, sep = "/"), part)
        verify <- ok & !is.na(md5[chunk])
        if (any(verify))
            ok[verify] <- unname(tools::md5sum(part[verify])) == md5[chunk][verify]
        file.rename(part[ok], file.path(to, chunk[ok]))
        unlink(part[!ok])
        failed <- c(failed, chunk[!ok])
    }
    result$n_failed <- length(failed)
    if (length(failed)) {
        warning(
            length(failed), " package file(s) failed in ", from,
            "; local index not updated:\n  ",
            paste(failed, collapse = "\n  "),
            call. = FALSE
        )
        return(result)
    }

    ## 4. install the index only once every file it lists is present
    index <- .MIRROR_INDEX_FILES[staged]
    file.copy(file.path(staging, index), to, overwrite = TRUE)
    unlink(file.path(to, .MIRROR_INDEX_FILES[!staged]))
    result$updated <- TRUE

    ## 5. remove files no longer in the index
    if (length(obsolete))
        result$n_removed <- sum(file.remove(file.path(to, obsolete)))

    result
}

## Download 'url' to 'destfile' concurrently with libcurl; returns a logical
## vector, named by basename(destfile), of successful downloads. libcurl
## reports only an overall status for vectorized downloads, but it does not
## create the destination file of a failed download, so success is judged by
## the presence of each file.
.download <- function(url, destfile) {
    unlink(destfile)
    tryCatch(
        suppressWarnings(utils::download.file(
            url, destfile, method = "libcurl", mode = "wb", quiet = TRUE
        )),
        error = function(e) NULL
    )
    ok <- file.exists(destfile)
    names(ok) <- basename(destfile)
    ok
}
