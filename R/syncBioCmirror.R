.MIRROR_INDEX_FILES <- c("PACKAGES", "PACKAGES.gz", "PACKAGES.rds")

.MANIFEST_PREFIX <- "api/v1/manifest"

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
#'      MD5 checksum differs from the expected one;
#'   3. verifies the MD5 checksum of each new download;
#'   4. installs the new index files only after all package files listed in
#'      the index are present, so the mirror never advertises a package file
#'      it does not have; and
#'   5. optionally removes package files no longer listed in the index
#'      (`prune = TRUE`).
#'
#'   Package files are downloaded concurrently with
#'   [curl::multi_download()], which keeps a pool of transfers busy (curl
#'   allows up to 6 connections per host, each multiplexing up to 10 HTTP/2
#'   streams) rather than waiting for one batch to finish before starting
#'   the next. Each file is written to a hidden `.<file>.part` file and moved
#'   into place once its checksum is verified. A transfer that fails part-way
#'   leaves its `.part` file behind, and the next run resumes it rather than
#'   starting over; `.part` files for files no longer needed are removed.
#'
#'   The expected MD5 checksum comes from the `MD5sum` field of the index or,
#'   where the index has none (as for Windows binaries), from the
#'   Bioconductor file manifest (`<source>/api/v1/manifest/<version>/<repo>.tsv.gz`).
#'   Files with no known checksum (e.g., versions without a manifest) are
#'   compared by file name only, which includes the package version.
#'
#'   Some repository paths on Bioconductor are symbolic links listed in
#'   `<source>/api/v1/manifest/index.json`; e.g., the devel annotation
#'   repository `packages/<devel>/data/annotation/src/contrib` links to the
#'   release one. The function downloads the files once, into the link
#'   target (which may belong to another Bioconductor version), and creates
#'   the same relative link locally. Where a link cannot be created (e.g., on
#'   Windows without the required privilege, or because a directory already
#'   exists at that path), the files are downloaded into the path directly. It
#'   also creates the `packages/release` and `packages/devel` links when their
#'   targets exist locally. Without `index.json`, no links are made.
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
#' @param type `character()` One or more package types to mirror: `source`
#'   (default), `win.binary`, `mac.binary.arm64`, or `mac.binary.x86_64`. The
#'   macOS types resolve to the folder Bioconductor uses for the version's R:
#'   `sonoma-arm64` (R >= 4.6) or `big-sur-arm64` (R 4.2 to 4.5) for
#'   `arm64`, and `big-sur-x86_64` (R >= 4.3) or `bin/macosx/contrib`
#'   (earlier) for `x86_64`. A specific folder can also be given as
#'   `mac.binary.<folder>`, e.g., `mac.binary.big-sur-arm64`, as in
#'   [utils::contrib.url()].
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
#' @param verbose `logical(1)` Whether to report progress (default `TRUE`).
#'
#' @returns A `tibble`, invisibly, with one row per repository and package
#'   type, and columns:
#'   * `version`: The Bioconductor version
#'   * `repoType`: The repository, e.g., `BioCsoft`
#'   * `type`: The package type, e.g., `source`
#'   * `path`: The repository path relative to `destdir`
#'   * `target`: The path the files were downloaded to; differs from `path`
#'     when `path` is a link on Bioconductor. Rows with the same `target`
#'     share one download, and so report the same counts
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
    verbose = TRUE
) {
    stopifnot(
        is.character(destdir), length(destdir) == 1L, !is.na(destdir),
        is.character(source), length(source) == 1L,
        is.logical(prune), length(prune) == 1L, !is.na(prune),
        is.logical(dryRun), length(dryRun) == 1L, !is.na(dryRun)
    )
    repoType <- match.arg(repoType, several.ok = TRUE)
    type <- unique(type)
    valid <- grepl("^(source|win\\.binary|mac\\.binary\\.[A-Za-z0-9_.-]+)$", type)
    if (!all(valid))
        stop("invalid 'type': ", paste(type[!valid], collapse = ", "))
    version <- as.character(version)
    source <- sub("/+$", "", source)

    rversions <- if (all(type == "source"))
        character()
    else
        .r_version_for_bioc(version)
    links <- .bioc_symlinks(source, verbose)
    manifests <- new.env(parent = emptyenv())

    grid <- expand.grid(
        version = version, repoType = repoType, type = type,
        stringsAsFactors = FALSE
    )
    grid$path <- vapply(seq_len(nrow(grid)), function(i)
        .mirror_contrib_path(
            grid$version[i], grid$repoType[i], grid$type[i],
            rversions[grid$version[i]]
        ), character(1L)
    )
    resolved <- lapply(grid$path, function(path) {
        res <- .resolve_links(path, links)
        if (!.can_link(destdir, res$links))
            res <- list(path = path, links = character())
        res
    })
    grid$target <- vapply(resolved, `[[`, character(1L), "path")

    sync <- function(path)
        .sync_contrib(
            from = paste(source, path, sep = "/"),
            to = file.path(destdir, path),
            ext = .pkg_ext(path),
            md5 = .manifest_md5(path, source, manifests),
            prune = prune, dryRun = dryRun, verbose = verbose
        )

    ## download each target once, then link the requested paths to it
    done <- list()
    results <- lapply(seq_len(nrow(grid)), function(i) {
        path <- grid$path[i]
        target <- grid$target[i]
        if (is.null(done[[target]])) {
            if (verbose)
                message("syncing ", target)
            done[[target]] <<- sync(target)
        }
        res <- done[[target]]
        crossed <- resolved[[i]]$links
        if (length(crossed) && !dryRun && res$updated) {
            if (!.make_links(destdir, crossed, verbose)) {
                if (verbose)
                    message("syncing ", path, " (no link)")
                grid$target[i] <<- path
                res <- sync(path)
            }
        }
        data.frame(grid[i, ], res)
    })
    if (!dryRun)
        .make_release_links(destdir, links, verbose)
    results <- tibble::as_tibble(do.call(rbind, results))
    invisible(results)
}

## Path of a repository's 'contrib' directory relative to the site root,
## e.g., packages/3.22/bioc/src/contrib
.mirror_contrib_path <- function(version, repoType, type, rversion) {
    repo <- repo_short_names[
        repo_short_names[["repo.name"]] == repoType, "url.name"
    ]
    contrib <- if (identical(type, "source")) {
        "src/contrib"
    } else if (identical(type, "win.binary")) {
        paste("bin/windows/contrib", rversion, sep = "/")
    } else {
        folder <- .mac_folder(sub("^mac\\.binary\\.", "", type), rversion)
        paste("bin/macosx", folder, rversion, sep = "/")
    }
    paste("packages", version, repo, contrib, sep = "/")
}

## The bin/macosx sub-folder, up to the R version, for an architecture
## ('arm64' or 'x86_64') or an explicit folder name, e.g., 'big-sur-arm64'
.mac_folder <- function(arch, rversion) {
    rversion <- package_version(rversion)
    switch(
        arch,
        arm64 =
            if (rversion >= "4.6") "sonoma-arm64/contrib"
            else if (rversion >= "4.2") "big-sur-arm64/contrib"
            else stop("no arm64 macOS binaries for R ", rversion),
        x86_64 =
            if (rversion >= "4.3") "big-sur-x86_64/contrib"
            else "contrib",
        paste(arch, "contrib", sep = "/")
    )
}

## Package file extension for a 'contrib' path
.pkg_ext <- function(path) {
    if (grepl("/bin/windows/", path)) "zip"
    else if (grepl("/bin/macosx/", path)) "tgz"
    else "tar.gz"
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
.sync_contrib <- function(
    from, to, ext, md5 = character(), prune, dryRun, verbose
) {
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
    ## prefer the index checksum; fall back to the manifest's
    md5 <- ifelse(is.na(db[, "MD5sum"]), md5[files], db[, "MD5sum"])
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

    ## 3. download into place via temporary names, resuming partial
    ##    downloads left by an earlier run; verify checksums
    dir.create(to, recursive = TRUE, showWarnings = FALSE)
    part <- file.path(to, paste0(".", todo, ".part"))
    leftover <- list.files(
        to, pattern = "^\\..*\\.part$", all.files = TRUE, full.names = TRUE
    )
    unlink(setdiff(leftover, part))
    ok <- .download(
        paste(from, todo, sep = "/"), part, resume = TRUE,
        progress = verbose && interactive()
    )
    verify <- ok & !is.na(md5[todo])
    if (any(verify)) {
        good <- unname(tools::md5sum(part[verify])) == md5[todo][verify]
        unlink(part[verify][!good])
        ok[verify] <- good
    }
    file.rename(part[ok], file.path(to, todo[ok]))
    failed <- todo[!ok]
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

## Download 'url' to 'destfile' concurrently with curl::multi_download();
## returns a logical vector, named by basename(destfile), of successful
## downloads. A download succeeds when the transfer completes with a non-error
## status (HTTP status 0, as for file:// URLs, or below 400). With 'resume =
## TRUE' an existing 'destfile' is continued from its end. The file of a
## failed transfer that made progress is kept, so a later call can resume it;
## any other failed download's file is removed, since it may hold an error
## page or have been written by a server that ignored the range request.
.download <- function(url, destfile, resume = FALSE, progress = FALSE) {
    ok <- logical(length(destfile))
    names(ok) <- basename(destfile)
    if (!length(url))
        return(ok)
    if (!resume)
        unlink(destfile)
    res <- curl::multi_download(
        url, destfile, resume = resume, progress = progress
    )
    if (anyNA(res[["success"]]))
        stop("download interrupted", call. = FALSE)
    http_ok <- res[["status_code"]] < 400
    ok[] <- res[["success"]] & http_ok
    size <- file.size(destfile)
    resumable <- !res[["success"]] & !is.na(size) &
        size > res[["resumefrom"]]
    unlink(destfile[!ok & !resumable])
    ok
}

## Normalize '.' and '..' in a relative path without touching the filesystem
.normpath <- function(path) {
    out <- character()
    for (part in strsplit(path, "/", fixed = TRUE)[[1L]]) {
        if (part %in% c("", "."))
            next
        if (part == ".." && length(out) && out[length(out)] != "..")
            out <- out[-length(out)]
        else
            out <- c(out, part)
    }
    paste(out, collapse = "/")
}

## Symbolic links under packages/ on the Bioconductor site, as a named
## character vector of relative targets (e.g., '../../3.24/...') named by
## link path; empty when index.json is unavailable
.bioc_symlinks <- function(source, verbose) {
    none <- character()
    file <- tempfile(fileext = ".json")
    on.exit(unlink(file))
    ok <- .download(paste(source, .MANIFEST_PREFIX, "index.json", sep = "/"), file)
    if (!ok)  {
        if (verbose)
            message("no ", .MANIFEST_PREFIX, "/index.json; not creating links")
        return(none)
    }
    links <- unlist(jsonlite::fromJSON(file)[["symlinks"]])
    if (is.null(links))
        return(none)
    links <- links[startsWith(names(links), "packages/")]
    links <- sub("/+$", "", links)
    keys <- names(links)
    resolved <- vapply(
        paste(dirname(keys), links, sep = "/"), .normpath, character(1L),
        USE.NAMES = FALSE
    )
    ## index.json decides which local paths get links: accept only plain
    ## relative links whose targets stay inside packages/
    safe <- grepl("^packages/[A-Za-z0-9._/-]+$", keys) &
        !grepl("(^|/)\\.\\.(/|$)", keys) &
        grepl("^[A-Za-z0-9._/-]+$", links) &
        startsWith(resolved, "packages/")
    if (!all(safe))
        warning(
            "ignoring unsafe links in index.json: ",
            paste(keys[!safe], collapse = ", "), call. = FALSE
        )
    links[safe]
}

## Follow the links in 'path'; returns the real path and the links crossed
.resolve_links <- function(path, links) {
    crossed <- character()
    for (i in seq_len(20L)) {
        parts <- strsplit(path, "/", fixed = TRUE)[[1L]]
        prefixes <- vapply(
            rev(seq_along(parts)),
            function(j) paste(parts[seq_len(j)], collapse = "/"),
            character(1L)
        )
        hit <- prefixes[prefixes %in% names(links)][1L]
        if (is.na(hit))
            return(list(path = path, links = crossed))
        crossed[hit] <- links[[hit]]
        rest <- substring(path, nchar(hit) + 1L)
        path <- paste0(
            .normpath(paste(dirname(hit), links[[hit]], sep = "/")), rest
        )
    }
    stop("too many links resolving ", path)
}

## Whether 'links' can be created under 'destdir': FALSE, with a warning,
## when a file or directory that is not a link is already in the way
.can_link <- function(destdir, links) {
    paths <- file.path(destdir, names(links))
    blocked <- file.exists(paths) & !nzchar(Sys.readlink(paths))
    if (any(blocked))
        warning(
            paste(paths[blocked], collapse = ", "),
            " exists and is not a link; mirroring it directly. Remove it to ",
            "link it to ", paste(links[blocked], collapse = ", "),
            call. = FALSE
        )
    !any(blocked)
}

## Create 'links' (targets named by link path) under 'destdir'; returns
## FALSE if any could not be created
.make_links <- function(destdir, links, verbose) {
    for (key in names(links)) {
        link <- file.path(destdir, key)
        target <- links[[key]]
        current <- Sys.readlink(link)
        if (identical(current, target))
            next
        if (nzchar(current))
            unlink(link)
        dir.create(dirname(link), recursive = TRUE, showWarnings = FALSE)
        if (!suppressWarnings(file.symlink(target, link))) {
            warning("could not link ", link, " to ", target, call. = FALSE)
            return(FALSE)
        }
        if (verbose)
            message("  linked ", key, " -> ", target)
    }
    TRUE
}

## Create packages/release and packages/devel when their targets exist
.make_release_links <- function(destdir, links, verbose) {
    keys <- intersect(c("packages/release", "packages/devel"), names(links))
    keys <- keys[dir.exists(file.path(destdir, "packages", links[keys]))]
    if (length(keys))
        suppressWarnings(.make_links(destdir, links[keys], verbose))
    invisible(NULL)
}

## MD5 checksums from the Bioconductor file manifest for the files in a
## 'contrib' path, named by file name; cached by manifest in 'cache'
.manifest_md5 <- function(path, source, cache) {
    pattern <- "^packages/([0-9.]+)/(.+)/(src|bin)/.*$"
    if (!grepl(pattern, path))
        return(character())
    name <- paste0(
        sub(pattern, "\\1", path), "/",
        gsub("/", "-", sub(pattern, "\\2", path)), ".tsv.gz"
    )
    if (is.null(cache[[name]])) {
        file <- tempfile(fileext = ".tsv.gz")
        on.exit(unlink(file))
        ok <- .download(
            paste(source, .MANIFEST_PREFIX, name, sep = "/"), file
        )
        cache[[name]] <- if (ok)
            utils::read.delim(
                file, header = FALSE, quote = "", comment.char = "",
                col.names = c("path", "size", "md5"),
                colClasses = "character"
            )
        else
            data.frame(path = character(), size = character(), md5 = character())
    }
    manifest <- cache[[name]]
    keep <- dirname(manifest[["path"]]) == path
    md5 <- manifest[["md5"]][keep]
    names(md5) <- basename(manifest[["path"]][keep])
    md5
}
