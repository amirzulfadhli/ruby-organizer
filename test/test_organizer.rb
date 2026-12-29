require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require "rbconfig"
require "json"

class TestOrganizer < Minitest::Test
  def setup
    @folder = Dir.mktmpdir("ruby-test-")
    @script = File.expand_path("../organizer.rb", __dir__)
  end

  def teardown
    FileUtils.remove_entry(@folder)
  end

  def run_organizer(*args, fail_move: false, fail_moves: "2", fail_history: false)
    command = [RbConfig.ruby]

    if fail_move
      command += ["-r", File.expand_path("support/fail_organizer_move.rb", __dir__)]
    end

    if fail_history
      command += ["-r", File.expand_path("support/fail_history_write.rb", __dir__)]
    end

    command += [@script, @folder, *args]
   
    Open3.capture3({"FAIL_MOVES" => fail_moves}, *command)
  end

  def test_dry_run_does_not_move_files
    source = File.join(@folder, "photo.jpg")
    File.write(source, "test image")

    output, errors, status = run_organizer("--dry-run")

    assert status.success?, errors
    assert File.exist?(source)
    refute Dir.exist?(File.join(@folder, "Images"))
    assert_includes output, "photo.jpg -> Images"
    refute_includes output, "DEBUG:"
  end

  def test_organizes_pdf
    source = File.join(@folder, "report.pdf")
    File.write(source, "test document")

    output, errors, status = run_organizer

    assert status.success?, errors
    assert File.exist?(
      File.join(@folder, "Documents", "report.pdf")
    )
    refute File.exist?(source)
  end

  def test_skips_duplicate_filename
    images = File.join(@folder, "Images")
    Dir.mkdir(images)

    source = File.join(@folder, "photo.jpg")
    existing = File.join(images, "photo.jpg")

    File.write(source, "new image")
    File.write(existing, "original image")

    output, errors, status = run_organizer

    assert status.success?, errors
    assert_includes output, "SKIPPED: photo.jpg"
    assert_equal "new image", File.read(source)
    assert_equal "original image", File.read(existing)
  end

  def test_history_recors_successful_move
    File.write(File.join(@folder, "report.pdf"), "test")

    _, errors, status = run_organizer

    assert status.success?, errors

    history_file = File.join(@folder, ".ruby_history.json")
    assert File.exist?(history_file)

    history = JSON.parse(File.read(history_file))

    assert_equal 1, history.length
    assert_equal File.join(@folder, "report.pdf"),
                  history[0]["source"]
    assert_equal File.join(@folder, "Documents", "report.pdf"),
                  history[0]["destination"]
    assert history[0].key?("moved_at")
  end

  def test_history_preserved_across_runs
    File.write(File.join(@folder, "first.pdf"), "first")
    _, errors, status = run_organizer
    assert status.success?, errors

    File.write(File.join(@folder, "second.pdf"), "second")
    _, errors, status = run_organizer
    assert status.success?, errors

    history = JSON.parse(
      File.read(File.join(@folder, ".ruby_history.json"))
    )

    assert_equal 2, history.length
    assert_equal(
      ["first.pdf", "second.pdf"],
      history.map { |entry| File.basename(entry["source"])}
    )
  end

  def test_missing_folder_shows_usage
    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script
    )

    assert_equal 1, status.exitstatus
    assert_includes output, "Usage:"
    refute_includes errors, "TypeError"
  end

  def test_nonexistent_folder_returns_error
    missing = File.join(@folder, "nonexistent")

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, missing
    )

    assert_equal 1, status.exitstatus
    assert_includes output, "does not exist"
    refute Dir.exist?(missing)
  end

  def test_dry_run_rejects_nonexistent_folder
    missing = File.join(@folder, "nonexistent")

    output, errprs, status = Open3.capture3(
      RbConfig.ruby, @script, missing, "--dry-run"
    )

    assert_equal 1, status.exitstatus
    assert_includes output, "does not exist"
    refute Dir.exist?(missing)
  end

  def test_rejects_unknown_option
    source =File.join(@folder, "report.pdf")
    File.write(source, "important data")

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, "--unknown"
    )

    assert_equal 1, status.exitstatus
    assert_includes output, "Unknown option"
    assert File.exist?(source)
    refute Dir.exist?(File.join(@folder, "Documents"))
  end

  def test_rejects_multiple_folder_arguments
    source = File.join(@folder, "report.pdf")
    File.write(source, "important data")

    extra_folder = File.join(@folder, "extra")
    Dir.mkdir(extra_folder)

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, extra_folder
    )

    assert_equal 1, status.exitstatus
    assert_includes output, "Expected exactly one folder"
    assert File.exist?(source)
    refute Dir.exist?(File.join(@folder, "Documents"))
  end

  def test_help_displays_usage
    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, "--help"
    )

    assert status.success?, errors
    assert_includes output, "Usage:"
    assert_includes output, "--dry-run"
    assert_includes output, "--help"
  end

  def test_custom_category
    config =  {
      "code" =>  [".rb", ".py", ".js"]
    }

    File.write(
      File.join(@folder, ".ruby_categories.json"),
      JSON.pretty_generate(config)
    )

    File.write(File.join(@folder, "hello.rb"), "puts 'Hello")

    output, errors, status = run_organizer

    assert status.success?, errors
    assert File.exist?(File.join(@folder, "Code", "hello.rb"))
  end

  def test_invalid_category_config_is_rejected
    config_file = File.join(@folder, ".ruby_categories.json")
    File.write(config_file, "{ invalid json }")

    source = File.join(@folder, "hello.rb")
    File.write(source, "puts, `Hello")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus
    assert_includes output, "Invalid category configuration"
    assert File.exist?(source)
    refute Dir.exist?(File.join(@folder, "others"))
  end

  def test_invalid_category_structure_is_rejected
    config_file = File.join(@folder, ".ruby_categories.json")

    File.write(config_file, JSON.generate(["Code", "Images"]))
    File.write(File.join(@folder, "hello.rb"), "puts, 'Hello")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus
    assert_includes output, "Invalid category structure"
    assert File.exist?(File.join(@folder, "hello.rb"))
    refute Dir.exist?(File.join(@folder, "others"))
  end

  def test_invalid_extension_list_is_rejected
    config_file = File.join(@folder, ".ruby_categories.json")

    File.write(config_file, JSON.generate({
      "Code" => ".rb"
    }))

    source = File.join(@folder, "hello.rb")
    File.write(source, "puts, 'Hello'")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus
    assert_includes output, "Invalid category extensions"
    assert File.exist?(source)
    refute Dir.exist?(File.join(@folder, "others"))
  end

  def test_unsafe_category_name_is_rejected
    config_file = File.join(@folder, ".ruby_categories.json")

    File.write(config_file, JSON.generate({
      "../outside" => [".rb"]
    }))

    source = File.join(@folder, "hello.rb")
    File.write(source, "important data")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus
    assert_includes output, "Invalid category name"
    assert File.exist?(source)
    assert_equal "important data", File.read(source)
    refute Dir.exist?(File.join(@folder, "Images"))
  end

  def test_invalid_extension_format_is_rejected
    config_file = File.join(@folder, ".ruby_categories.json")

    File.write(config_file, JSON.generate({
      "code" => ["rb", ".py"]
    }))

    source = File.join(@folder, "hello.rb")
    File.write(source, "important data")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus
    assert_includes output, "Invalid extension format", errors
    assert File.exist?(source)
    refute Dir.exist?(File.join(@folder, "code"))
  end

  def test_custom_category_overrides_default
    config_file = File.join(@folder, ".ruby_categories.json")

    File.write(config_file, JSON.generate({
      "Artwork" => [".jpg"]
    }))

    source = File.join(@folder, "photo.jpg")
    File.write(source, "image data")

    output, errors, status = run_organizer

    assert status.success?, errors
    assert File.exist?(File.join(@folder, "Artwork", "photo.jpg")), output
    refute File.exist?(File.join(@folder, "Images", "photo.jpg"))
    refute File.exist?(source)
  end

  def test_default_category_fallback
    config_file = File.join(@folder, ".ruby_categories.json")

    File.write(config_file, JSON.generate({
      "Code" => [".rb", ".py"]
    }))

    source = File.join(@folder, "report.pdf")
    File.write(source, "important document")

    output, errors, status = run_organizer

    assert status.success?, errors
    assert File.exist?(File.join(@folder, "Documents", "report.pdf"))
    refute File.exist?(source)
    assert File.exist?(config_file)
  end

  def test_duplicate_custom_extensions_are_rejected
    config_file = File.join(@folder, ".ruby_categories.json")

    File.write(config_file, JSON.generate({
      "Code" => [".rb", ".py"],
      "Scripts" => [".rb", ".js"]
    }))

    source = File.join(@folder, "hello.rb")
    File.write(source, "important data")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus
    assert_includes output, "Duplicate category extension", errors
    assert File.exist?(source)
    refute Dir.exist?(File.join(@folder, "code"))
  end

  def test_case_insensitive_duplicate_extensions
    config_file = File.join(@folder, ".ruby_categories.json")

    File.write(config_file, JSON.generate({
      "code" => [".rb"],
      "Scripts" => [".RB"]
    }))

    source = File.join(@folder, "hello.rb")
    File.write(source, "important data")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus, errors
    assert_includes output, "Duplicate category extension"
    assert_equal "important data", File.read(source)
    refute Dir.exist?(File.join(@folder, "Code"))
  end

  def test_symlinked_category_folder_is_rejected
    outside = Dir.mktmpdir("ruby-outside-")
    linked = File.join(@folder, "Code")

    begin
    File.symlink(outside, linked)
    rescue Errno::EACCES, Errno::EPERM, NotImplementedError
      puts "Symlink is not permitted"
    end

    File.write(
      File.join(@folder, ".ruby_categories.json"),
      JSON.generate({ "Code" => [".rb"]})
    )

    source = File.join(@folder, "hello.rb")
    File.write(source, "important data")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus, errors
    assert_includes output, "Unsafe category folder", errors
    assert_equal "important data", File.read(source)
    refute File.exist?(File.join(outside, "hello.rb"))
  ensure
    FileUtils.remove_entry(outside) if outside && Dir.exist?(outside)
  end

  def test_duplicate_category_name_is_rejected
    config_file = File.join(@folder, ".ruby_categories.json")

    File.write(config_file, JSON.generate({
      "images" => [".rb"]
    }))

    source = File.join(@folder, "hello.rb")
    File.write(source, "important data")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus, errors
    assert_includes output, "Duplicate category name", errors
    assert_equal "important data", File.read(source)
    refute Dir.exist?(File.join(@folder, "Images"))
  end

  def test_invalid_history_json_is_rejected
    history_file = File.join(@folder, ".ruby_history.json")
    File.write(history_file, "{invalid json}")

    source = File.join(@folder, "report.pdf")
    File.write(source, "important data")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus
    assert_includes output, "Invalid history file"
    assert_equal "important data", File.read(source)
    refute Dir.exist?(File.join(@folder, "Documents"))
  end

  def test_invalid_history_structure_is_rejected
    history_file = File.join(@folder, ".ruby_history.json")
    File.write(history_file, JSON.generate({
      "source" => "report.pdf"
    }))

    source = File.join(@folder, "report.pdf")
    File.write(source, "important data")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus
    assert_includes output, "Invalid history structure", errors
    assert_equal "important data", File.read(source)
    refute Dir.exist?(File.join(@folder, "Documents"))
  end

  def test_invalid_history_entry_is_rejected
    history_file = File.join(@folder, ".ruby_history.json")

    File.write(history_file, JSON.generate([{
      "source" => nil,
      "destination" => "Documents/report.pdf"
    }]))

    source = File.join(@folder, "report.pdf")
    File.write(source, "important data")

    output, errors, status = run_organizer

    assert_equal 1, status.exitstatus
    assert_includes output, "Invalid history entries"
    assert_equal "important data", File.read(source)
    refute Dir.exist?(File.join(@folder, "Documents"))
  end

  def test_failed_history_write_preserves_old_history
    history_file = File.join(@folder, ".ruby_history.json")
    original_history = JSON.pretty_generate([])

    File.write(history_file, original_history)

    source = File.join(@folder, "report.pdf")
    File.write(source, "important data")

    helper = File.expand_path("support/fail_history_write.rb", __dir__)

    output, errors, status = Open3.capture3(
      RbConfig.ruby, "-r", helper, @script, @folder
    )

    temp_files = Dir.glob(File.join(@folder, ".ruby_history.json.tmp-*"))

    assert_empty temp_files

    assert_equal 1, status.exitstatus
    assert_includes errors, "Simulated interrupted history write"
    assert_equal original_history, File.read(history_file)
  end

  def test_history_failure_restores_original_file
    history_file = File.join(@folder, ".ruby_history.json")
    File.write(history_file, "[]")

    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    File.write(source, "important data")

    helper = File.expand_path("support/fail_history_write.rb", __dir__)

    output, errors, status = Open3.capture3(
      RbConfig.ruby, "-r", helper, @script, @folder
    )

    assert_equal 1, status.exitstatus
    assert_includes errors, "Simulated interrupted history write"

    assert File.exist?(source),
      "STDOUT: #{output.inspect}\nSTDERR: #{errors.inspect}\nDestination exists #{File.exist?(destination)}"
    assert_equal "important data", File.read(source)
    refute File.exist?(destination)
  end

  def test_history_failure_restores_multiple_files
    history_file = File.join(@folder, ".ruby_history.json")
    File.write(history_file, "[]")

    files = ["report.pdf", "notes.pdf"]

    files.each do |filename|
      File.write(File.join(@folder, filename), filename)
    end

    helper = File.expand_path("support/fail_history_write.rb", __dir__)

    output, errors, status = Open3.capture3(
      RbConfig.ruby, "-r", helper, @script, @folder
    )

    assert_equal 1, status.exitstatus
    assert_includes errors, "Simulated interrupted history write"

    files.each do |filename|
      source = File.join(@folder, filename)
      destination = File.join(@folder, "Documents", filename)

      assert File.exist?(source), "#{filename} was not restored"
      assert_equal filename, File.read(source)
      refute File.exist?(destination)
    end

    assert_equal "[]", File.read(history_file)
  end

  def test_successful_history_save_cleans_temp_files
    source = File.join(@folder, "report.pdf")
    history_file = File.join(@folder, ".ruby_history.json")

    File.write(source, "important data")

    output, errors, status = run_organizer

    assert_equal 0, status.exitstatus, errors
    assert File.exist?(history_file)

    temp_files = Dir.glob(File.join(@folder, ".ruby_history.json.tmp-*"))

    assert_empty temp_files
  end

  def test_rollback_does_not_overwrite_existing_source
    history_file = File.join(@folder, ".ruby_history.json")
    File.write(history_file, "[]")

    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    File.write(source, "important data")

    helper = File.expand_path("support/fail_history_with_collision.rb", __dir__)

    output, errors, status = Open3.capture3(
      RbConfig.ruby, "-r", helper, @script, @folder
    )

    assert_equal 1, status.exitstatus,
      "STDOUT: #{output.inspect}\nSTDERR: #{errors.inspect}"

    assert_includes errors, "Simulated history failure with source collision"
    assert_includes errors, "ROLLBACK SKIPPED"
    assert_includes errors, "MANUAL RECOVERY REQUIRED"

    assert_equal "new external data", File.read(source)
    assert_equal "important data", File.read(destination)
    assert_equal "[]", File.read(history_file)
  end

  def test_rollback_failure_requires_manual_recovery
    history_file = File.join(@folder, ".ruby_history.json")
    File.write(history_file, "[]")

    source = File.join(@folder, "report.pdf")
    destination = File.join(@folder, "Documents", "report.pdf")

    File.write(source, "important data")

    helper = File.expand_path("support/fail_history_and_rollback.rb", __dir__)

    output, errors, status = Open3.capture3(
      RbConfig.ruby, "-r", helper, @script, @folder
    )

    assert_equal 1, status.exitstatus, errors

    assert_includes errors, "Simulated history write failure"
    assert_includes errors, "ROLLBACK FAILED"

    assert File.exist?(destination)
    assert_equal "important data", File.read(destination)
    refute File.exist?(source)

    assert_equal "[]", File.read(history_file)

    assert_includes errors, "MANUAL RECOVERY REQUIRED"
  end

  def test_recursive_option_is_accepted
    source = File.join(@folder, "report.pdf")
    File.write(source, "important data")

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder,"--recursive", "--dry-run"
    )

    assert_equal 0, status.exitstatus,
      "STDOUT: #{output}\nSTDEER: #{errors}"

    assert File.exist?(source)
  end

  def test_recursive_organizes_nested_files
    subfolder = File.join(@folder, "notes.pdf")
    Dir.mkdir(subfolder)

    source = File.join(subfolder, "notes.pdf")
    destination = File.join(@folder, "Documents", "notes.pdf")

    File.write(source, "lecture notes")

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, "--recursive"
    )

    assert_equal 0, status.exitstatus, errors
    assert File.exist?(destination),
      "STDOUT: #{output.inspect}\n" \
      "STDDERR: #{errors.inspect}\n" \
      "Source exist: #{File.exist?(source)}"
    assert_equal "lecture notes", File.read(destination)
    refute File.exist?(source)
  end

  def test_recursive_history_records_original_path
    subfolder = File.join(@folder, "University")
    Dir.mkdir(subfolder)

    source = File.join(subfolder, "notes.pdf")
    destination = File.join(@folder, "Documents", "notes.pdf")
    history_file = File.join(@folder, ".ruby_history.json")

    File.write(source, "lecturenotes")

    outpur, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, "--recursive"
    )

    assert_equal 0, status.exitstatus, errors
    assert File.exist?(destination)

    history = JSON.parse(File.read(history_file))
    assert_equal File.expand_path(source), history.last["source"]
    assert_equal File.expand_path(destination), history.last["destination"]
  end

  def test_recursive_files_can_be_undone
    subfolder = File.join(@folder, "University")
    Dir.mkdir(subfolder)

    source = File.join(subfolder, "notes.pdf")
    destination = File.join(@folder, "Documents", "notes.pdf")

    File.write(source, "lecture notes")

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, "--recursive"
    )

    assert_equal 0, status.exitstatus, errors
    assert File.exist?(destination)
    refute File.exist?(source)

    undo_script = File.expand_path("../undo.rb", __dir__)

    _, errors, status = Open3.capture3(
      RbConfig.ruby, undo_script, @folder, "--apply"
    )

    assert_equal 0, status.exitstatus, errors
    assert File.exist?(source)
    assert_equal "lecture notes", File.read(source)
    refute File.exist?(destination)
  end

  def test_recursive_duplicate_filenames_are_preserved
    university = File.join(@folder, "University")
    work = File.join(@folder, "Work")

    Dir.mkdir(university)
    Dir.mkdir(work)

    first = File.join(university, "notes.pdf")
    second = File.join(work, "notes.pdf")
    destination = File.join(@folder, "Documents", "notes.pdf")

    File.write(first, "university notes")
    File.write(second, "work notes")

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, "--recursive"
    )

    assert_equal 0, status.exitstatus, errors
    assert File.exist?(destination)

    remaining = [first, second].select { |path| File.exist?(path)}

    assert_equal 1, remaining.length

    contents = [
      File.read(destination),
      File.read(remaining.first)
    ]

    assert_equal ["university notes", "work notes"].sort, contents.sort

    history_file = File.join(@folder, ".ruby_history.json")
    history = JSON.parse(File.read(history_file))

    assert_equal 1, history.length
  end

  def test_recursive_skips_existing_category_folders
    documents = File.join(@folder, "Documents")
    Dir.mkdir(documents)

    source = File.join(documents, "photo.jpg")
    destination = File.join(@folder, "Images", "photo.jpg")

    File.write(source, "existing image")

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, "--recursive"
    )

    assert_equal 0, status.exitstatus, errors

    assert File.exist?(source)
    assert_equal "existing image", File.read(source)
    refute File.exist?(destination)

    history_file = File.join(@folder, ".ruby_history.json")
    refute File.exist?(history_file)
  end

  def test_recursive_skips_directory_symlinks
    Dir.mktmpdir("ruby-external-") do |outside|
      external_file = File.join(outside, "private.pdf")
      File.write(external_file, "private data")

      linked_folder = File.join(@folder, "LinkedOutside")

      begin
        File.symlink(outside, linked_folder)
      rescue Errno::EPERM, Errno::EACCES, NotImplementedError
        skip "Directory symlink creation not permitted"
      end
      
      output, errors, status = Open3.capture3(
        RbConfig.ruby, @script, @folder, "--recursive"
      )

      assert_equal 0, status.exitstatus, errors

      assert File.symlink?(linked_folder)
      assert_equal "private data", File.read(external_file)
    
      destination = File.join(@folder, "Documents", "private.pdf")
      refute File.exist?(destination)

      history_file = File.join(@folder, ".ruby_history.json")
      refute File.exist?(history_file)
    end
  end

  def test_recursive_dry_run_preserves_nested_files
    subfolder = File.join(@folder, "University")
    Dir.mkdir(subfolder)

    source = File.join(subfolder, "notes.pdf")
    destination = File.join(@folder, "Documents", "notes.pdf")
    history_file = File.join(@folder, ".ruby_history.json")

    File.write(source, "lecture notes")

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, "--recursive", "--dry-run"
    )

    assert_equal 0, status.exitstatus, errors

    assert File.exist?(source)
    assert_equal "lecture notes", File.read(source)

    refute File.exist?(destination)
    refute File.exist?(history_file)
    refute Dir.exist?(File.join(@folder, "Documents"))

    assert_includes output, "notes.pdf -> Documents"
  end

  def test_recursive_skips_git_directory
    git_folder = File.join(@folder, ".git")
    Dir.mkdir(git_folder)

    config = File.join(git_folder, "config")
    File.write(config, "repository metadata")

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, "--recursive"
    )

    assert_equal 0, status.exitstatus, errors

    assert File.exist?(config)
    assert_equal "repository metadata", File.read(config)

    refute File.exist?(File.join(@folder, "Others", "config"))
  end

  def test_recursive_skips_other_version_control_folders
    [".svn", ".hg"].each do |name|
      folder = File.join(@folder, name)
      Dir.mkdir(folder)

      File.write(File.join(folder, "metadata.txt"), name)
    end

    output, errors, status = Open3.capture3(
      RbConfig.ruby, @script, @folder, "--recursive"
    )

    assert_equal 0, status.exitstatus, errors

    [".svn", ".hg"].each do |name|
      original = File.join(@folder, name, "metadata.txt")
      assert File.exist?(original),
          "Missing: #{original}\n" \
          "STDOUT: #{output.inspect}" \
          "STDERR: #{errors.inspect}"
      assert_equal name, File.read(original)
    end

    refute File.exist?(File.join(@folder, "Documents", "metadata.txt"))
  end

  def test_move_failure_preserves_successful_history
    first = File.join(@folder, "report.pdf")
    second = File.join(@folder, "notes.pdf")

    File.write(first, "first document")
    File.write(second, "second document")

    output, errors, status = run_organizer(fail_move: true)

    assert_equal 1, status.exitstatus

    history_file = File.join(@folder, ".ruby_history.json")

    assert File.exist?(history_file), "Successful move was not recorded"

    history = JSON.parse(File.read(history_file))

    assert_equal 1, history.length

    entry = history.first

    assert File.exist?(entry["destination"])
    refute File.exist?(entry["source"])
    
    remaining = [first, second].select do |path|
      File.exist?(path)
    end

    assert_equal 1, remaining.length
    assert_includes errors, "Simulated move failure"
  end

  def test_continues_after_move_failure
    files = ["report.pdf", "notes.pdf", "assignment.pdf"]

    files.each do |file|
      File.write(File.join(@folder, file), file)
    end

    output, errors, status = run_organizer(fail_move: true)

    assert_equal 1, status.exitstatus
    assert_includes errors, "Simulated move failure"

    history_file = File.join(@folder, ".ruby_history.json")
    history = JSON.parse(File.read(history_file))

    assert_equal 2, history.length

    remaining = files.select do |file|
      File.exist?(File.join(@folder, file))
    end

    assert_equal 1, remaining.length

    history.each do |entry|
      assert File.exist?(entry["destination"])
      refute File.exist?(entry["source"])
    end

    undo_script = File.expand_path("../undo.rb", __dir__)

    undo_output, undo_errors, undo_status = Open3.capture3(
      RbConfig.ruby, undo_script, @folder, "--apply"
    )

    assert undo_status.success?, undo_errors

    files.each do |file|
      source = File.join(@folder, file)
      destination = File.join(@folder, "Documents", file)

      assert File.exist?(source)
      assert_equal file, File.read(source)
      refute File.exist?(destination)
    end

    assert_empty JSON.parse(File.read(history_file))
  end

  def test_multiple_move_failures
    files = ["one.pdf", "two.pdf", "three.pdf", "foyr.pdf"]

    files.each do |file|
      File.write(File.join(@folder, file), file)
    end

    output, errors, status = run_organizer(fail_move: true, fail_moves: "2,4")

    assert_equal 1, status.exitstatus
    assert_equal 2, errors.scan("Simulated move failure").length

    history_file = File.join(@folder, ".ruby_history.json")
    history = JSON.parse(File.read(history_file))

    assert_equal 2, history.length

    files.each do |file|
      source = File.join(@folder, file)
      destination = File.join(@folder, "Documents", file)

      if File.exist?(source)
        assert_equal file, File.read(source)
        refute File.exist?(destination)
      else
        assert File.exist?(destination)
        assert_equal file, File.read(destination)
      end
    end

    history.each do |entry|
      assert File.exist?(entry["destination"])
      refute File.exist?(entry["source"])
    end
  end

  def test_combined_move_and_history_failure
    files = ["one.pdf", "two.pdf", "three.pdf", "foyr.pdf"]

    files.each do |file|
      File.write(File.join(@folder, file), file)
    end

    output, errors, status = run_organizer(fail_move: true, fail_history: true)

    assert_equal 1, status.exitstatus
    assert_includes errors, "Simulated move failure"
    assert_includes errors, "History save failed"

    files.each do |file|
      source = File.join(@folder, file)
      destination = File.join(@folder, "Documents", file)

      assert File.exist?(source)
      assert_equal file, File.read(source)
      refute File.exist?(destination)
    end

    history_file = File.join(@folder, ".ruby_history.json")

    refute File.exist?(history_file)
  end
end