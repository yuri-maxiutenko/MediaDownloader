using System.Linq;

using MediaDownloader.Data.Models;

using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;

namespace MediaDownloader.Data;

public class DataContextFactory : IDesignTimeDbContextFactory<DataContext>
{
    public DataContext CreateDbContext(string[] args)
    {
        var connectionString = args?.FirstOrDefault();
        var optionsBuilder = new DbContextOptionsBuilder<DataContext>();
        optionsBuilder.UseSqlite(connectionString);
        return new DataContext(optionsBuilder.Options);
    }
}

public class DataContext : DbContext
{
    public DataContext(DbContextOptions<DataContext> optionsBuilderOptions) : base(optionsBuilderOptions)
    {
    }

    // Set<T>() instead of auto-properties: no CS8618 under nullable reference types. EF Core
    // suppresses that warning for the compiler, but dotnet format does not apply the suppressor.
    public DbSet<HistoryRecord> History => Set<HistoryRecord>();
    public DbSet<DownloadFolder> DownloadFolders => Set<DownloadFolder>();
}
