# BioCmirrors

## Introduction

The `BioCmirrors` package provides functions to check the health status
of Bioconductor mirrors. The package is useful for users who want to
ensure that the mirror they are using is up-to-date and has all the
packages available. The package also provides a list of all available
mirrors and their statistics. The capital `C` in `BioCmirrors` is
intentional to be consistent with the `chooseBioCmirror` function in the
`utils` package.

## Installation

Currently, the package can only be found on GitHub. To install it, use
the following:

``` r
if (!requireNamespace("BiocManager", quietly=TRUE))
    install.packages("BiocManager")

BiocManager::install("Bioconductor/BioCmirrors")
```

## Quick Start

``` r
library(BioCmirrors)
```

## Mirror Health Checks

The `checkBioCmirror` function checks the health status of a
Bioconductor mirror including the main Bioconductor URL:

``` r
url <- "https://bioconductor.org"
checkBioCmirror(mirror = url)
#> https://bioconductor.org/packages/3.24/bioc/src/contrib/PACKAGES 
#>                                                             TRUE
```

The function can also be run interactively, where it will display a list
of mirrors to choose from:

``` r
checkBioCmirror()
#' Secure BioC mirrors 
#' 
#'  1: 0-Bioconductor (World-wide) [https]   2: USA (Boston) [https]               
#'  3: Germany (Gottingen) [https]           4: Japan (Wako) [https]               
#'  5: Taiwan (Hsinchu) [https]              6: China (Peking) [https]             
#'  7: China (Nanjing) [https]               8: China (Hefei Anhui) [https]        
#'  9: Norway (Bergen) [https]              10: Denmark (Aalborg) [https]          
#' 11: Sweden (Umea) [https]                12: (other mirrors)                    
#' 
#' 
#' Selection: 3
#' https://ftp.gwdg.de/pub/misc/bioconductor/packages/bioc/src/contrib/PACKAGES 
#'                                                                         TRUE 
```

## List of Mirrors

The `listBioCmirrors` function returns a list of all available
Bioconductor mirrors:

``` r
mirrors <- listBioCmirrors()
mirrors
#> # A tibble: 34 × 10
#>    Name  Country City  URL   Host  Maintainer    OK CountryCode Comment Protocol
#>    <chr> <chr>   <chr> <chr> <chr> <chr>      <int> <chr>       <chr>   <chr>   
#>  1 0-Bi… 0-Bioc… Worl… http… Bioc… Bioconduc…     1 us          "secur… https   
#>  2 0-Bi… 0-Bioc… Worl… http… Bioc… Bioconduc…     1 us          "secur… http    
#>  3 USA … USA     Bost… http… Posi… Joshua Sp…     1 us          "secur… https   
#>  4 USA … USA     Bost… http… Posi… Joshua Sp…     1 us          "secur… http    
#>  5 Germ… Germany Dort… http… Depa… Uwe Ligge…     1 de          ""      https   
#>  6 Germ… Germany Dort… http… Depa… Uwe Ligge…     1 de          ""      http    
#>  7 Germ… Germany Gott… http… GWDG  Tim Ehler…     1 de          "secur… https   
#>  8 Germ… Germany Gott… http… GWDG  Tim Ehler…     1 de          "secur… http    
#>  9 Japa… Japan   Wako  http… RIKE… Itoshi NI…     1 jp          "secur… https   
#> 10 Japa… Japan   Wako  http… RIKE… Itoshi NI…     1 jp          "secur… http    
#> # ℹ 24 more rows
```

The `tibble` output can be used to filter the mirrors by country:

``` r
mirrors |>
    dplyr::filter(.data[["Country"]] == "USA")
#> # A tibble: 2 × 10
#>   Name   Country City  URL   Host  Maintainer    OK CountryCode Comment Protocol
#>   <chr>  <chr>   <chr> <chr> <chr> <chr>      <int> <chr>       <chr>   <chr>   
#> 1 USA (… USA     Bost… http… Posi… Joshua Sp…     1 us          secure… https   
#> 2 USA (… USA     Bost… http… Posi… Joshua Sp…     1 us          secure… http
```

## Mirror Statistics

The `BioCmirrorStats` function returns details about the `PACKAGES` file
time stamp, the number of packages available, and the number of packages
mirrored. The function can be used to check the status of a specific
mirror. In this example, we reproduce the output of
`utils::chooseBioCmirror()` by creating a named string with the URL of
the mirror in Germany:

``` r
url <- "https://ftp.gwdg.de/pub/misc/bioconductor"
de_mirror <- c("Germany (Gottingen) [https]" = url)
stats <- BioCmirrorStats(mirror = de_mirror)
stats
#> Bioconductor version: 3.24
#> Bioconductor mirror:
#>    https://ftp.gwdg.de/pub/misc/bioconductor
#> PACKAGES timestamp: 
#> Query timestamp: 2026-12-08 21:00 UTC
#> Bioconductor software packages: 2488
#> Mirror packages: 2488
#> Mirror software packages: 2488
#> Missing mirror software packages: 0
#> 
#> Out-of-date mirror software packages: 0
```

The summary lists any Bioconductor packages that are missing from the
mirror or that have a newer version on Bioconductor. A mirror that
synchronizes regularly may still lag by a few packages between updates.

## Creating a mirror

Bioconductor package files are served from cloud storage, which does not
offer an `rsync` endpoint. Instead, `syncBioCmirror()` builds and
refreshes a local mirror from the package repositories themselves: it
reads each repository’s `PACKAGES` index, downloads only new or changed
package files (verified against the index `MD5sum`), and then installs
the index. The local directory uses the same layout as
<https://bioconductor.org>, so serving it over HTTP(S) gives a valid
`BioC_mirror`.

``` r
## preview a first sync of the software repository
syncBioCmirror("/srv/bioconductor", repoType = "BioCsoft", dryRun = TRUE)
## mirror source and Windows binary packages for two Bioconductor versions
syncBioCmirror(
    "/srv/bioconductor",
    version = c("3.22", "3.23"),
    repoType = c("BioCsoft", "BioCworkflows", "BioCbooks"),
    type = c("source", "win.binary")
)
```

Repeated runs are incremental, so the function can be scheduled, e.g.,
with `cron`. Once the directory is served, check it with
`checkBioCmirror()` and `BioCmirrorStats()`.

### Comparison with `mirror-sync`

The [bioc-mirror-index](https://github.com/LiNk-NY/bioc-mirror-index)
repository’s `bin/mirror-sync` script also mirrors Bioconductor, but
copies every file listed in the Bioconductor file manifest with
`rclone`. `syncBioCmirror()` suits a mirror that R installs from, run
where only R is available. `mirror-sync` suits a copy of the full
package tree, e.g., for indexing package code.

|  | `mirror-sync` (bash + rclone) | `syncBioCmirror()` (R) |
|----|----|----|
| File list from | The file manifest (`api/v1/manifest/<v>/<repo>.tsv.gz`) | Each repository’s `PACKAGES` index |
| What it copies | Everything under `packages/<v>/<repo>` (Archive, vignettes, `VIEWS`, …), filtered with `INCLUDE`/`EXCLUDE` | Package files and `PACKAGES*` only |
| Versions | Release and devel from `index.json`, plus `EXTRA_VERSIONS` | Any versions given |
| Versions without a manifest (e.g., 3.22) | Not supported | Supported; files without a checksum are compared by name |
| File checks | Size and modification time | MD5 from `PACKAGES`, else from the manifest |
| Links in `index.json` | Recreates all links for release and devel | Follows links on the synced paths (downloading once into the target) and links `release` and `devel` |
| macOS binaries | As listed in the manifest | `mac.binary.arm64` / `mac.binary.x86_64` resolve to the folder for the version’s R |
| Obsolete files | Never deleted | Deleted when no longer in the index (`prune = TRUE`) |
| Index update | Copied with the other files | Installed only after every file it lists is present |
| Overlapping runs, run record | Lock file; `.mirror-sync/last-sync` | Neither |
| Requires | `bash`, `curl`, `jq`, `rclone` | R, `BiocManager`, `curl`, `jsonlite` |
| Downloads | Parallel `rclone` transfers | Concurrent `curl::multi_download()` transfers; interrupted downloads resume |

# Session Info

<details>

<summary>

Click to expand
</summary>

``` r
sessionInfo()
#> R version 4.6.1 Patched (2026-07-12 r90246)
#> Platform: x86_64-pc-linux-gnu
#> Running under: Ubuntu 26.04.1 LTS
#> 
#> Matrix products: default
#> BLAS:   /usr/lib/x86_64-linux-gnu/blas/libblas.so.3.12.1 
#> LAPACK: /home/mramos/src/svn/r-4-6/inst/lib/R/lib/libRlapack.so;  LAPACK version 3.12.1
#> 
#> locale:
#>  [1] LC_CTYPE=en_US.UTF-8       LC_NUMERIC=C              
#>  [3] LC_TIME=en_US.UTF-8        LC_COLLATE=en_US.UTF-8    
#>  [5] LC_MONETARY=en_US.UTF-8    LC_MESSAGES=en_US.UTF-8   
#>  [7] LC_PAPER=en_US.UTF-8       LC_NAME=C                 
#>  [9] LC_ADDRESS=C               LC_TELEPHONE=C            
#> [11] LC_MEASUREMENT=en_US.UTF-8 LC_IDENTIFICATION=C       
#> 
#> time zone: America/New_York
#> tzcode source: system (glibc)
#> 
#> attached base packages:
#> [1] stats     graphics  grDevices utils     datasets  methods   base     
#> 
#> other attached packages:
#> [1] BioCmirrors_0.99.1
#> 
#> loaded via a namespace (and not attached):
#>  [1] vctrs_0.7.3         httr_1.4.9          cli_3.6.6          
#>  [4] knitr_1.52          rlang_1.3.0         xfun_0.63          
#>  [7] otel_0.3.0          generics_0.1.4      glue_1.8.1         
#> [10] RCurl_1.98-1.20     htmltools_0.5.9     rmarkdown_2.32     
#> [13] evaluate_1.0.5      tibble_3.3.1        bitops_1.1-0       
#> [16] fastmap_1.2.0       yaml_2.3.12         lifecycle_1.0.5    
#> [19] BiocManager_1.30.27 compiler_4.6.1      dplyr_1.2.1        
#> [22] codetools_0.2-20    pkgconfig_2.0.3     digest_0.6.39      
#> [25] R6_2.6.1            tidyselect_1.2.1    utf8_1.2.6         
#> [28] curl_8.2.0          pillar_1.11.1       magrittr_2.0.5     
#> [31] tools_4.6.1
```

</details>
