using System.Threading;

namespace OrbitRing
{
    // Updated on the WPF dispatcher. Resuming creates a new token so work
    // queued before lock or sleep cannot become valid again on wake.
    internal sealed class DesktopSession
    {
        private CancellationTokenSource current = new CancellationTokenSource();
        internal CancellationToken Token => current.Token;
        internal bool Suspended => current.IsCancellationRequested;

        internal bool Update(bool locked, bool sleeping)
        {
            bool suspend = locked || sleeping;
            if (suspend == Suspended) return false;
            if (suspend) current.Cancel();
            else {
                current.Dispose();
                current = new CancellationTokenSource();
            }
            return true;
        }
    }
}
