using System.Diagnostics;

using MediaDownloader.Download.Models;

namespace MediaDownloader.Download;

public interface IDownloader
{
    Task<DownloadItem?> GetItemsAsync(
        string? link,
        DownloadFormatType downloadFormatType,
        DataReceivedEventHandler onErrorDataReceived,
        CancellationToken cancellationToken);

    Task<bool> DownloadItemAsync(
        string downloadFilePath,
        string link,
        DownloadFormatType downloadFormatType,
        DataReceivedEventHandler onOutputReceived,
        DataReceivedEventHandler onErrorReceived,
        CancellationToken cancellationToken);

    Task<bool> UpdateAsync(
        DataReceivedEventHandler onOutputReceived,
        DataReceivedEventHandler onErrorReceived,
        CancellationToken cancellationToken);
}
