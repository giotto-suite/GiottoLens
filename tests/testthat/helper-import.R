# Importing datasets (adr/0035)

# A Xenium output folder for detection: empty files where the reader only
# looks for names, and experiment.xenium
fake_xenium <- function(parent = tempfile("xen")) {
    d <- file.path(parent, "outs")
    dir.create(file.path(d, "morphology_focus"), recursive = TRUE)
    for (f in c("transcripts.parquet", "cell_boundaries.parquet", "nucleus_boundaries.parquet",
            "cells.parquet", "cell_feature_matrix.h5", "gene_panel.json",
            "morphology_focus/ch0000_dapi.ome.tif", "morphology_focus/ch0001_18s.ome.tif"))
        writeLines("x", file.path(d, f))
    jsonlite::write_json(list(pixel_size = 0.2125, run_name = "run 1", num_cells = 1234L,
        analysis_sw_version = "xenium-3.0"), file.path(d, "experiment.xenium"), auto_unbox = TRUE)
    writeLines("x", file.path(parent, "slide_he_image.ome.tif"))
    writeLines("x", file.path(parent, "slide_he_imagealignment.csv"))
    d
}

# A MERSCOPE region folder for detection: empty files where the reader only
# looks for names, experiment.json in the folder above, and one mosaic image
fake_merscope <- function(parent = tempfile("mer")) {
    d <- file.path(parent, "region_R1")
    dir.create(file.path(d, "images"), recursive = TRUE)
    for (f in c("detected_transcripts.parquet", "cell_boundaries.parquet", "cell_by_gene.csv",
            "cell_metadata.csv", "images/mosaic_DAPI_z3.tif",
            "images/micron_to_mosaic_pixel_transform.csv"))
        writeLines("x", file.path(d, f))
    jsonlite::write_json(list(experimentName = "colon 1", panelName = "P1", fovCount = 929L,
        softwareVersion = "234b"), file.path(parent, "experiment.json"), auto_unbox = TRUE)
    d
}
