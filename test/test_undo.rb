require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "json"
require "open3"
require "rbconfig"

class TestUndo < Minitest::Test
  def setup
    @folder = Dir.mktmpdir("ruby-undo-")
    @script = File.expand_path("../undo.rb", __dir__)
  end

  def teardown
    FileUtils.remove_entry(@folder) if  @folder && Dir.exist?(@folder)
  end

  def run_undo(apply: false, fail_move: false, fail_unlink: false, fail_history: false, fail_rollback: false, fail_collision: false, fail_cross_device: false)
    args = [RbConfig.ruby]

    if fail_move
      args += ["-r", File.expand_path("support/fail_move.rb", __dir__)]
    end

    if fail_unlink
      args += ["-r", File.expand_path("support/fail_unlink.rb", __dir__)]
    end

    if fail_history
      args += ["-r", File.expand_path("support/fail_history_write.rb", __dir__)]
    end

    if fail_rollback
      args += ["-r", File.expand_path("support/fail_undo_rollback.rb", __dir__)]
    end

    if fail_collision
      args += ["-r", File.expand_path("support/fail_undo_with_collision.rb", __dir__)]
    end

    if fail_cross_device
      args += ["-r", File.expand_path("support/fail_cross_device.rb", __dir__)]
    end

    args += [@script, @folder]
    args << "--apply" if apply

    Open3.capture3(*args)
  end

  def save_history(entries)
    File.write(
      File.join(@folder, ".ruby_history.json"),
      JSON.pretty_generate(entries)
    )
  end

  def read_history
    JSON.parse(
      File.read(File.join(@folder, ".ruby_history.json"))
    )
  end

  def test_valid_undo_preview
    destination = File.join(@folder, "Documents", "report.pdf")
    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "test")

    save_history([{
      "source" => File.join(@folder, "report.pdf"),
      "destination" => destination
    }])

    original_history = read_history

    output, errors, status = run_undo

    assert status.success?, errors
    assert_includes output, "WOULD RESTORE"
    assert File.exist?(destination)
    refute_includes output, "Folder:"
    refute_includes output, "Apply mode:"
    assert_equal original_history, read_history
  end

  def test_duplicates_history_is_skipped
    destination = File.join(@folder, "Documents", "report.pdf")
    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "test")

    entry = {
      "source" => File.join(@folder, "report.pdf"),
      "destination" => destination
    }

    save_history([entry, entry])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_equal 1, output.scan("RESTORED:").length
    assert_includes output, "SKIPPED: Duplicate history path"
    assert_empty read_history
  end

  def test_existing_original_is_not_overwritten
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(source, "original")
    File.write(destination, "organized")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    original_history = read_history

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "SKIPPED: Original location occupied"
    assert_equal "original", File.read(source)
    assert_equal "organized", File.read(destination)
    assert_equal original_history, read_history
  end

  def test_missing_destination_is_skipped
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output,  "SKIPPED: Destination missing"
    refute File.exist?(source)
    refute File.exist?(destination)
  end

  def test_missing_parent_directory_is_skipped
    source = File.join(@folder, "Missing", "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "test")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "SKIPPED: Original parent directory missing"

    assert File.exist?(destination)
    refute File.exist?(source)
  end

  def test_apply_restores_file
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "test content")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert File.exist?(source)
    refute File.exist?(destination)
    assert_equal "test content", File.read(source)
    refute_includes output, "Parent directory exist"
    assert_empty read_history
  end

  def test_outside_source_is_skipped
    source = File.join(File.dirname(@folder), "outside.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "test")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "SKIPPED: Path outside selected folder"
    assert File.exist?(destination)
    refute File.exist?(source)
  end

  def test_path_traversal_is_skipped
    source = File.join(@folder, "..", "#{File.basename(@folder)}-outside.pdf" )
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "test")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "SKIPPED: Path outside selected folder"
    assert File.exist?(destination)
    refute File.exist?(source)
  end

  def test_symlink_destination_is_skipped
    source = File.join(@folder, "report.pdf")
    target = File.join(@folder, "Documents", "real.pdf")
    destination = File.join(@folder, "Documents", "linked.pdf")

    FileUtils.mkdir_p(File.dirname(target))
    File.write(target, "original content")

    begin
      File.symlink(target, destination)
    rescue Errno::EACCES, Errno::EPERM, NotImplementedError
      skip "Symlink creation not permitted"
    end

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "SKIPPED: Unsupported file path"
    assert File.exist?(target)
    assert File.symlink?(destination)
    refute File.exist?(source)
  end

  def test_directionary_destination_is_skipped
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(destination)

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "SKIPPED: Unsupported file path"
    assert Dir.exist?(destination)
    refute File.exist?(source)
  end

  def test_failed_move_preserves_file
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    original_history = read_history

    output, errors, status = run_undo(apply: true, fail_move: true)

    assert_equal 1, status.exitstatus

    assert_includes output, "FAILED: Could not restore"
    assert_includes errors, "Permission denied"
    assert File.exist?(destination)
    refute File.exist?(source)

    assert_equal "important data", File.read(destination)
    assert_equal original_history, read_history
  end


  def test_multiple_failed_moves
    files = ["first.pdf", "second.pdf"]

    entries = files.map do |name|
      source = File.join(@folder, name)
      destination = File.join(@folder, "documents", name)

      FileUtils.mkdir_p(File.dirname(destination))
      File.write(destination, "test")

      {"source" => source, "destination" => destination}
    end

    save_history(entries)

    output, errors, status = run_undo(apply: true, fail_move: true)

    assert_equal 1, status.exitstatus

    assert_equal 2, output.scan("FAILED: Could not restore").length
    assert_equal 2, errors.scan("Reason: Permission denied").length

    files.each do |name|
      assert File.exist?(File.join(@folder, "Documents", name))
      refute File.exist?(File.join(@folder, name))
    end
  end

  def test_symlinked_parent_is_skipped
    outside = Dir.mktmpdir("undo-outside-")
    linked = File.join(@folder, "Linked")

    begin
      File.symlink(outside, linked)
    rescue Errno::EACCES, Errno::EPERM, NotImplementedError
      skip "Directory symlink not  permitted"
    end

    source = File.join(linked, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")
    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "test")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "SKIPPED: Unsafe file path"
    assert File.exist?(destination)
    refute File.exist?(source)
  ensure
    FileUtils.remove_entry(outside) if outside && Dir.exist?(outside)
  end

  def test_broken_symlink_source_is_skipped
    source = File.join(@folder, "report.pdf")
    target = File.join(@folder, "missing.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    begin
      File.symlink(target, source)
    rescue Errno::EACCES, Errno::EPERM, NotImplementedError
      skip "Symlink creation  not permitted"
    end

    save_history([{
      "source" => source,
      "destination" =>destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "SKIPPED: Original location occupied"
    assert File.symlink?(source)
    assert File.exist?(destination)
  end

  def test_unlink_failure_preserves_files
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    original_history = read_history

    output, errors, status = run_undo(apply: true, fail_unlink: true)

    assert_equal 1, status.exitstatus
    assert_includes output, "PARTIAL: Restore incomplete"
    assert File.exist?(destination)
    assert File.exist?(source)

    assert_equal "important data", File.read(destination)
    assert_equal "important data", File.read(source)
    assert File.identical?(source, destination)
    assert_equal original_history, read_history

    retry_output, retry_errors, retry_status = run_undo(apply: true)

    assert retry_status.success?, retry_errors
    assert_includes retry_output, "RECOVERED: Incomplete restoration"

    assert File.exist?(source)
    refute File.exist?(destination)

    assert_equal "important data", File.read(source)
    assert_empty read_history
  end

  def test_same_source_and_destination_is_skipped
    path = File.join(@folder, "report.pdf")
    File.write(path, "important data")

    save_history ([{
      "source" => path,
      "destination" => path
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "SKIPPED:"
    assert File.exist?(path)
    assert_equal "important data", File.read(path)
  end

  def test_case_variant_paths_are_skipped
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "REPORT.PDF")

    File.write(source, "important data")

    skip "Requires case-insensitive filesystem" unless File.identical?(source, destination)

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "SKIPPED:"
    assert File.exist?(source)
    assert_equal "important data", File.read(source)
  end

  def test_recovery_unlink_failure_preserves_files
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    original_history = read_history

    _, _, first_status = run_undo(apply: true, fail_unlink: true)
    assert_equal 1, first_status.exitstatus

    output, errors, status = run_undo(apply: true, fail_unlink: true)
    assert_equal 1, status.exitstatus

    assert_includes output, "FAILED: Could not complete recovery"
    assert File.identical?(source, destination)
    assert_equal "important data", File.read(source)
    assert_equal "important data", File.read(destination)
    assert_equal original_history, read_history
  end

  def test_invalid_history_aborts_before_restoration
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    save_history([
      {"source" => nil, "destination" => destination},
      {"source" => source, "destination" => destination}
    ])

    output, errors, status = run_undo(apply: true)

    assert_equal 1, status.exitstatus
    refute File.exist?(source)
    assert_equal "important data", File.read(destination)
  end

  def test_empty_source_path_is_rejected
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    save_history([{
      "source" => "",
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert_equal 1, status.exitstatus
    assert File.exist?(destination)
    assert_equal "important data", File.read(destination)
  end

  def test_whitespace_only_source_path_is_rejected
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    save_history([{
      "source" => "     ",
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert_equal 1, status.exitstatus
    assert File.exist?(destination)
    assert_equal "important data", File.read(destination)
  end

  def test_empty_destination_path_is_rejected
    source = File.join(@folder, "report.pdf")
    File.write(source, "important data")

    save_history([{
      "source" => source,
      "destination" => ""
    }])

    output, errors, status = run_undo(apply: true)

    assert_equal 1, status.exitstatus
    assert File.exist?(source)
    assert_equal "important data", File.read(source)
  end

  def test_help_displays_usage
    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, "--help"
    )

    assert status.success?, errors
    assert_includes output, "Usage:"
    assert_includes output, "--apply"
    assert_includes output, "--help"
  end

  def test_repeated_undo
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "test")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "RESTORED:"
    assert_empty read_history

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    refute_includes output, "RESTORED:"
    refute_includes output, "SKIPPED:"
    assert_equal "test", File.read(source)
    assert_empty read_history
  end

  def test_mixes_restoration_history
    report_source = File.join(@folder, "report.pdf")
    report_destination = File.join(@folder, "Documents", "report.pdf")

    photo_source = File.join(@folder, "photo.jpg")
    photo_destination = File.join(@folder, "Images", "photo.jpg")

    FileUtils.mkdir_p(File.dirname(report_destination))
    FileUtils.mkdir_p(File.dirname(photo_destination))

    File.write(report_destination, "report")
    File.write(photo_destination, "organized photo")
    File.write(photo_source, "original photo")

    report_entry = {
      "source" => report_source,
      "destination" => report_destination
    }

    photo_entry = {
      "source" => photo_source,
      "destination" => photo_destination
    }

    save_history([report_entry, photo_entry])

    output, errors, status = run_undo(apply: true)

    assert status.success?, errors
    assert_includes output, "RESTORED:"
    assert_includes output, "SKIPPED: Original location occupied"

    assert_equal "report", File.read(report_source)
    refute File.exist?(report_destination)

    assert_equal "original photo", File.read(photo_source)
    assert_equal "organized photo", File.read(photo_destination)

    assert_equal [photo_entry], read_history
  end

  def test_history_write_failure
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    original_history = read_history

    output, errors, status = run_undo(apply: true, fail_history: true)

    assert_equal 1, status.exitstatus
    assert_includes errors, "History update failed"
    assert_includes output, "ROLLED BACK:"
    assert_equal original_history, read_history

    assert File.exist?(destination)
    assert_equal "important data", File.read(destination)
    refute File.exist?(source)

    retry_output, retry_errors, retry_status = run_undo(apply: true)

    assert retry_status.success?, retry_errors
    assert_includes retry_output, "RESTORED:"
    assert_equal "important data", File.read(source)
    refute File.exist?(destination)
    assert_empty read_history
  end

  def test_rollback_failure_preserves_file
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    original_history = read_history

    output, errors, status = run_undo(
      apply: true,
      fail_rollback: true
    )

    assert_equal 1, status.exitstatus
    assert_includes errors, "History update failed"
    assert_includes errors, "ROLLBACK FAILED:"
    assert_includes errors, "MANUAL RECOVERY REQUIRED"

    assert File.exist?(source)
    assert_equal "important data", File.read(source)
    refute File.exist?(destination)

    assert_equal original_history, read_history
  end

  def test_rollback_collision_preserves_both_files
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    original_history = read_history

    output, errors, status = run_undo(apply: true, fail_collision: true)

    assert_equal 1, status.exitstatus
    assert_includes errors, "History update failed"
    assert_includes errors, "ROLLBACK SKIPPED:"
    assert_includes errors, "MANUAL RECOVERY REQUIRED"

    assert_equal "important data", File.read(source)
    assert_equal "new external data", File.read(destination)

    refute File.identical?(source, destination)

    assert_equal original_history, read_history
  end

  def test_cross_device_failure_preserves_file
    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    FileUtils.mkdir_p(File.dirname(destination))
    File.write(destination, "important data")

    save_history([{
      "source" => source,
      "destination" => destination
    }])

    original_history = read_history

    output, errors, status = run_undo(apply: true, fail_cross_device: true)

    assert_equal 1, status.exitstatus
    assert_includes output, "FAILED: Could not restore"
    assert_includes errors, "Simulated cross device link failure"

    assert File.exist?(destination)
    assert_equal "important data", File.read(destination)
    refute File.exist?(source)
    assert_equal original_history, read_history
  end
end