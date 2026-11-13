module FailHistorywithCollision
  def write(path, *args, **kwargs)
    filename = File.basename(path.to_s)

    if File.basename(path.to_s).start_with?(".ruby_history.json.tmp-")
      folder = File.dirname(path.to_s)
      original = File.join(folder, "report.pdf")

      File.write(original, "new external data")

      raise IOError, "Simulated history failure with source collision"
    end

    super
  end
end

File.singleton_class.prepend(FailHistorywithCollision)