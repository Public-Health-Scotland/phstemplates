#' Read Sensitivity Label
#' @description Reads the PHS/NHS sensitivity label from a Word or Excel file
#' or an openxlsx2 workbook object. Returns the label name, "No label" if none
#' is found, or errors if the label is unknown.
#'
#' @param file Path to a file (.xlsx, .xlsm, .docx, .docm), or an openxlsx2
#'   [openxlsx2::wbWorkbook] object.
#' @return The sensitivity label name, or "No label" if none is found.
#' @examples
#' wb <- openxlsx2::wb_workbook() |>
#'   openxlsx2::wb_add_worksheet("Sheet1") |>
#'   apply_sensitivity_label("OFFICIAL")
#'
#' read_sensitivity_label(wb)
#'
#' \dontrun{
#' read_sensitivity_label("myfile.xlsx")
#' }
#' @family Sensitivity Label functions
#' @export
#' @md
read_sensitivity_label <- function(file) {
  if (missing(file)) {
    cli::cli_abort("{.arg file} is missing with no default.")
  }

  if (is.null(file)) {
    cli::cli_abort("{.arg file} must not be {.val NULL}.")
  }

  is_workbook <- inherits(file, "wbWorkbook")

  if (!is_workbook) {
    file_ext <- validate_sensitivity_file(file, mode = "read")
  }

  ## Extracting label within Excel workbooks ----

  if (is_workbook || file_ext %in% c("xlsx", "xlsm")) {
    wb <- if (is_workbook) file else openxlsx2::wb_load(file)
    mips <- openxlsx2::wb_get_mips(wb)

    if (is.null(mips) || length(mips) == 0L || mips == "") {
      return("No label")
    }

    # Retain exact matching where possible, otherwise parse the XML
    label_name <- which(sensitivity_label_xml == mips) |> names()

    if (length(label_name) == 0L) {
      label_name <- extract_sensitivity_label(mips)
    }

  } else {
    ## Extracting label within Word docs ----
    zipdir <- tempfile()
    on.exit(unlink(zipdir, recursive = TRUE), add = TRUE)

    utils::unzip(file, exdir = zipdir)

    label_file_exists <- file.exists(file.path(
      zipdir,
      "docMetadata",
      "LabelInfo.xml"
    ))

    if (label_file_exists) {
      mips <- xml2::read_xml(file.path(
        zipdir,
        "docMetadata",
        "LabelInfo.xml"
      ))

      label_name <- extract_sensitivity_label(mips)
    } else {
      return("No label")
    }
  }

  if (length(label_name) == 0L) {
    if (is_workbook) {
      cli::cli_abort("Unknown sensitivity label ID found in workbook.")
    }

    cli::cli_abort(
      "Unknown sensitivity label ID found in file {.path {file}}."
    )
  }

  label_name
}


#' Apply Sensitivity Label
#' @description Applies a PHS/NHS sensitivity label to a Word or Excel file
#' or an openxlsx2 workbook object. Supported labels are "Personal", "OFFICIAL",
#' and "OFFICIAL_SENSITIVE_VMO" (visual markings only).
#'
#' For a file path, the function applies the label and saves the modified file
#' in place. For a workbook object, it returns a modified copy of the workbook
#' without saving it to disk or modifying the input workbook.
#'
#' @inheritParams read_sensitivity_label
#' @param label Sensitivity label. One of "Personal", "OFFICIAL", or
#'   "OFFICIAL_SENSITIVE_VMO".
#' @return Invisibly, the file path if a file path was supplied, or the modified
#'   [openxlsx2::wbWorkbook] object if a workbook was supplied.
#' @family Sensitivity Label functions
#' @export
#' @md
#' @examples
#' wb <- openxlsx2::wb_workbook() |>
#'   openxlsx2::wb_add_worksheet("Sheet1") |>
#'   apply_sensitivity_label("OFFICIAL")
#'
#' read_sensitivity_label(wb)
#'
#' \dontrun{
#' apply_sensitivity_label("myfile.xlsx", "Personal")
#' openxlsx2::wb_save(wb, "myfile.xlsx")
#' }
apply_sensitivity_label <- function(file, label) {
  if (missing(file)) {
    cli::cli_abort("{.arg file} is missing with no default.")
  }

  if (missing(label)) {
    cli::cli_abort("{.arg label} is missing with no default.")
  }

  if (is.null(file)) {
    cli::cli_abort("{.arg file} must not be {.val NULL}.")
  }

  if (is.null(label)) {
    cli::cli_abort("{.arg label} must not be {.val NULL}.")
  }

  if (
    !is.character(label) || length(label) != 1L || is.na(label) || label == ""
  ) {
    cli::cli_abort(
      "{.arg label} must be a single non-empty character string."
    )
  }

  valid_labels <- names(sensitivity_label_xml)
  if (!label %in% valid_labels) {
    cli::cli_abort(
      "{.arg label} must be one of {.or {.val {valid_labels}}}, not {.val {label}}."
    )
  }

  xml <- sensitivity_label_xml[[label]]

  if (inherits(file, "wbWorkbook")) {
    wb <- openxlsx2::wb_add_mips(file, xml)

    cli::cli_alert_success(
      "Sensitivity label {.val {label}} successfully applied to workbook."
    )

    return(invisible(wb))
  }

  file_ext <- validate_sensitivity_file(file, mode = "write")

  ## Apply label to Excel workbooks ----

  if (file_ext %in% c("xlsx", "xlsm")) {
    wb <- openxlsx2::wb_load(file)
    wb <- openxlsx2::wb_add_mips(wb, xml)
    openxlsx2::wb_save(wb, file)
  }

  ## Apply label to Word docs ----

  if (file_ext %in% c("docx", "docm")) {
    # Parsing input
    file_dir <- dirname(file)
    file_name <- tools::file_path_sans_ext(basename(file))

    # Zipping process needs its own directory
    zipdir <- tempfile()
    on.exit(unlink(zipdir, recursive = TRUE), add = TRUE)

    utils::unzip(file, exdir = zipdir)

    # Formatting as xml, not character data.
    xml <- xml2::as_xml_document(xml)

    # Create the dir using that name if needed
    if (!dir.exists(file.path(zipdir, "/docMetadata"))) {
      dir.create(
        file.path(zipdir, "/docMetadata"),
        showWarnings = FALSE,
        recursive = TRUE
      )
    }

    # Write the XML data to the temp directory
    xml2::write_xml(
      xml,
      file.path(zipdir, "docMetadata", "LabelInfo.xml"),
      useBytes = TRUE
    )

    # Update content file with new child node if needed
    content <- xml2::read_xml(file.path(zipdir, "/[Content_Types].xml"))
    content_required <- !grepl("docMetadata", content)

    if (content_required) {
      new_node <- xml2::xml_add_child(content, .value = "Override")

      xml2::xml_set_attrs(
        new_node,
        c(
          PartName = "/docMetadata/LabelInfo.xml",
          ContentType = "application/vnd.ms-office.classificationlabels+xml"
        )
      )

      xml2::write_xml(
        content,
        file.path(zipdir, "/[Content_Types].xml"),
        useBytes = TRUE
      )
    }

    # Update .rels file with new child node if needed
    rels_file <- xml2::read_xml(file.path(zipdir, "/_rels/.rels"))
    rels_required <- !grepl("docMetadata", rels_file)

    if (rels_required) {
      xml2::xml_set_attrs(
        xml2::xml_add_child(rels_file, .value = "Relationship"),
        c(
          Id = "rId6",
          Type = "http://schemas.microsoft.com/office/2020/02/relationships/classificationlabels",
          Target = "docMetadata/LabelInfo.xml"
        )
      )

      xml2::write_xml(
        rels_file,
        file.path(zipdir, "/_rels/.rels"),
        useBytes = TRUE
      )
    }

    # Delete original file
    file.remove(file)

    newzip <- file.path(
      normalizePath(file_dir),
      paste0(file_name, ".", tools::file_ext(file))
    )

    zip::zip(
      zipfile = newzip,
      files = list.files(zipdir),
      recurse = TRUE,
      include_directories = FALSE,
      root = zipdir,
      mode = "mirror"
    )
  }

  cli::cli_alert_success(
    "Sensitivity label {.val {label}} successfully applied to {.path {basename(file)}}."
  )

  invisible(file)
}

# Validate a file path and return its lower-case extension.
validate_sensitivity_file <- function(file, mode, call = parent.frame()) {
  mode <- match.arg(mode, c("read", "write"))

  if (!is.character(file) || length(file) != 1L || is.na(file) || file == "") {
    cli::cli_abort(
      "{.arg file} must be a single non-empty character string or a {.cls wbWorkbook} object.",
      call = call
    )
  }

  file_ext <- tolower(tools::file_ext(file))

  if (!file_ext %in% c("xlsx", "xlsm", "docx", "docm")) {
    cli::cli_abort(
      "{.arg file} must be an Excel workbook or Word document with {.val .xlsx}, {.val .xlsm}, {.val .docx}, {.val .docm} extension, not {.val .{file_ext}}.",
      call = call
    )
  }

  access_mode <- switch(mode, read = 4L, write = 6L)

  if (file.access(file, mode = access_mode) != 0L) {
    if (!file.exists(file)) {
      cli::cli_abort(
        "File {.path {file}} does not exist.",
        call = call
      )
    }

    cli::cli_abort(
      "You do not have {mode} permissions on {.path {file}}.",
      call = call
    )
  }

  file_ext
}

# Extract a sensitivity label from its XML representation.
extract_sensitivity_label <- function(mips) {
  if (!inherits(mips, "xml_document")) {
    mips <- xml2::read_xml(mips)
  }

  label_node <- xml2::xml_find_first(
    mips,
    "//*[local-name()='label' and namespace-uri()='http://schemas.microsoft.com/office/2020/mipLabelMetadata']"
  )

  if (inherits(label_node, "xml_missing")) {
    return("No label")
  }

  id_value <- xml2::xml_attr(label_node, "id")

  # If the label ID is the same as the site ID, return no label
  if (identical(id_value, xml2::xml_attr(label_node, "siteId"))) {
    return("No label")
  }

  # Remove braces from the GUID
  id_value <- gsub("[{}]", "", id_value)

  label_id <- grep(
    id_value,
    unlist(sensitivity_label_xml),
    fixed = TRUE,
    ignore.case = TRUE
  )

  names(sensitivity_label_xml)[label_id]
}
