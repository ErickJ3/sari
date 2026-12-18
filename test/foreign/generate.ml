let () =
  Foreign.generate
    ~grants:
      [
        (("<host>.Host.FileIO", "sr_host_read"), "Files");
        (("<host>.Host.FileIO", "sr_host_write"), "Files");
        (("<host>.Host.FileIO", "sr_host_ready"), "Files");
      ]
    Fixture.providers
