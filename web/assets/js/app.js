/**
 * AudioAgent recordings-only web shell.
 */

const API_BASE = 'api.php';
const PAGE_SIZE = 50;
const AUDIO_EXTENSIONS = new Set(['mp3', 'm4a', 'm4b', 'aac', 'ogg', 'flac', 'wav', 'wma', 'opus', 'aiff', 'aif', 'aifc', 'caf', 'mp4']);

const state = {
    recordings: {
        directories: JSON.parse(localStorage.getItem('recording_directories') || localStorage.getItem('qm_directories') || '[]'),
        files: [],
        filteredFiles: [],
        selectedFiles: [],
        currentPage: 0,
        editingFileIndex: null,
        highlightPath: null
    },
    isRecording: false,
    currentQuery: ''
};

document.addEventListener('DOMContentLoaded', async function () {
    console.log('AudioAgent recordings-only shell initialized');
    initSearch();
    syncOfficialDirectory();
    renderDirectories();
    await loadAllFiles(true);
});

function initSearch() {
    const searchInput = document.getElementById('global-search');
    if (!searchInput) return;

    searchInput.addEventListener('input', (event) => {
        window.handleSearchInput(event.target.value);
    });

    searchInput.addEventListener('keydown', (event) => {
        if (event.key === 'Enter') {
            event.preventDefault();
            window.handleSearch(searchInput.value);
        }
    });
}

function syncOfficialDirectory() {
    if (!window.recordPath) return;
    if (!state.recordings.directories.includes(window.recordPath)) {
        state.recordings.directories.unshift(window.recordPath);
        saveDirectories();
    }
}

function saveDirectories() {
    localStorage.setItem('recording_directories', JSON.stringify(state.recordings.directories));
}

function showAlert(message, level = 'info') {
    const banner = document.getElementById('status-banner');
    if (!banner) return;

    const styles = {
        success: { background: '#dcfce7', color: '#166534' },
        danger: { background: '#fee2e2', color: '#991b1b' },
        warning: { background: '#fef3c7', color: '#92400e' },
        info: { background: '#dbeafe', color: '#1d4ed8' }
    };
    const style = styles[level] || styles.info;

    banner.textContent = message;
    banner.style.background = style.background;
    banner.style.color = style.color;
    banner.classList.remove('hidden');

    clearTimeout(showAlert.timeoutId);
    showAlert.timeoutId = setTimeout(() => banner.classList.add('hidden'), 3000);
}

function formatBytes(bytes) {
    if (!bytes || bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    const exponent = Math.min(Math.floor(Math.log(bytes) / Math.log(1024)), units.length - 1);
    const value = bytes / Math.pow(1024, exponent);
    return `${value.toFixed(value >= 10 || exponent === 0 ? 0 : 1)} ${units[exponent]}`;
}

function formatDate(timestamp) {
    if (!timestamp) return 'Unknown date';
    return new Date(timestamp * 1000).toLocaleString();
}

function escapeHtml(value) {
    return String(value)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

function isAudioFile(file) {
    const extension = (file.name.split('.').pop() || '').toLowerCase();
    return AUDIO_EXTENSIONS.has(extension);
}

function updateDeleteButton() {
    const button = document.getElementById('btn-delete-recordings');
    if (!button) return;

    const count = state.recordings.selectedFiles.length;
    button.disabled = count === 0;
    button.textContent = count > 0 ? `🗑️ Delete (${count})` : '🗑️ Delete';
}

function updateCount() {
    const countLabel = document.getElementById('recordings-count');
    if (!countLabel) return;

    const total = state.recordings.filteredFiles.length;
    countLabel.textContent = `${total} recording${total === 1 ? '' : 's'}`;
}

function applyFilter() {
    const query = state.currentQuery.trim().toLowerCase();
    state.recordings.filteredFiles = state.recordings.files.filter((file) => {
        if (!isAudioFile(file)) return false;
        if (!query) return true;
        return file.name.toLowerCase().includes(query);
    });

    state.recordings.currentPage = 0;
    renderRecordings();
}

async function loadAllFiles(force = false) {
    void force;

    if (state.recordings.directories.length === 0) {
        state.recordings.files = [];
        applyFilter();
        return;
    }

    const requests = state.recordings.directories.map(async (path) => {
        try {
            const response = await fetch(`${API_BASE}?action=list_directory&path=${encodeURIComponent(path)}`);
            const data = await response.json();
            if (!data.success) {
                throw new Error(data.error || `Failed to scan ${path}`);
            }
            return data.files || [];
        } catch (error) {
            console.error('Directory load failed:', path, error);
            showAlert(`Failed to scan ${path}`, 'warning');
            return [];
        }
    });

    const results = await Promise.all(requests);
    state.recordings.files = results.flat().filter(isAudioFile);
    state.recordings.files.sort((left, right) => (right.mtime || 0) - (left.mtime || 0));
    state.recordings.selectedFiles = state.recordings.selectedFiles.filter((path) => state.recordings.files.some((file) => file.path === path));
    applyFilter();
}

function renderDirectories() {
    const container = document.getElementById('recording-directories');
    if (!container) return;

    if (state.recordings.directories.length === 0) {
        container.innerHTML = '<div class="empty-state">No folders added yet.</div>';
        return;
    }

    container.innerHTML = state.recordings.directories.map((directory, index) => {
        const isOfficial = window.recordPath && directory === window.recordPath;
        return `
            <div style="display:inline-flex; align-items:center; gap:8px; padding:8px 12px; background:white; border:1px solid var(--border-color); border-radius:999px; box-shadow:var(--shadow-sm); margin:0 8px 8px 0; max-width:100%;">
                <span style="font-size:0.85rem; color:var(--text-primary); overflow:hidden; text-overflow:ellipsis; white-space:nowrap; max-width:520px;">${escapeHtml(directory)}</span>
                ${isOfficial ? '<span style="font-size:0.75rem; color:var(--success-color);">Default</span>' : `<button class="btn-locate" style="opacity:1;" onclick="removeDirectory(${index})" title="Remove folder">✕</button>`}
            </div>
        `;
    }).join('');
}

function renderRecordings() {
    const container = document.getElementById('recordings-file-list');
    const pagination = document.getElementById('recordings-pagination');
    const pageInfo = document.getElementById('recordings-page-info');

    if (!container || !pagination || !pageInfo) return;

    updateDeleteButton();
    updateCount();

    if (state.recordings.filteredFiles.length === 0) {
        pagination.classList.add('hidden');
        container.innerHTML = '<div class="empty-state" style="padding:32px; text-align:center; color:var(--text-secondary);">No recordings found.</div>';
        return;
    }

    const totalPages = Math.max(1, Math.ceil(state.recordings.filteredFiles.length / PAGE_SIZE));
    state.recordings.currentPage = Math.min(state.recordings.currentPage, totalPages - 1);

    const start = state.recordings.currentPage * PAGE_SIZE;
    const pageFiles = state.recordings.filteredFiles.slice(start, start + PAGE_SIZE);

    container.innerHTML = pageFiles.map((file) => {
        const checked = state.recordings.selectedFiles.includes(file.path) ? 'checked' : '';
        const highlighted = state.recordings.highlightPath === file.path ? 'highlight-new' : '';
        return `
            <div class="file-item ${highlighted}" data-path="${escapeHtml(file.path)}">
                <input type="checkbox" ${checked} onchange="toggleRecordingSelection('${encodeURIComponent(file.path)}', this.checked)" aria-label="Select recording">
                <div class="file-item-content">
                    <div class="file-main">
                        <div class="file-info">
                            <div class="file-name">🎵 ${escapeHtml(file.name)}</div>
                            <div class="file-meta">${escapeHtml(file.durationStr || '0:00')} • ${escapeHtml(formatBytes(file.size))} • ${escapeHtml(formatDate(file.mtime))}</div>
                        </div>
                        <div class="file-actions">
                            <button class="btn btn-secondary" onclick="previewRecording('${encodeURIComponent(file.path)}')">Preview</button>
                            <button class="btn btn-secondary" onclick="locateRecording('${encodeURIComponent(file.path)}')">Finder</button>
                            <button class="btn btn-secondary" onclick="renameRecording('${encodeURIComponent(file.path)}')">Rename</button>
                            <button class="btn btn-danger" onclick="deleteRecording('${encodeURIComponent(file.path)}')">Delete</button>
                        </div>
                    </div>
                </div>
            </div>
        `;
    }).join('');

    pageInfo.textContent = `Page ${state.recordings.currentPage + 1} of ${totalPages}`;
    pagination.classList.toggle('hidden', totalPages <= 1);
    pagination.querySelector('button:first-child').disabled = state.recordings.currentPage === 0;
    pagination.querySelector('button:last-child').disabled = state.recordings.currentPage >= totalPages - 1;
}

window.changePage = function (delta) {
    state.recordings.currentPage += delta;
    renderRecordings();
};

window.handleSearchInput = function (value) {
    const clearButton = document.getElementById('search-clear');
    if (clearButton) {
        clearButton.classList.toggle('hidden', !value);
    }
    state.currentQuery = value;
    applyFilter();
};

window.handleSearch = function (value) {
    state.currentQuery = value;
    applyFilter();
};

window.closeSearch = function () {
    const input = document.getElementById('global-search');
    if (input) input.value = '';
    state.currentQuery = '';
    applyFilter();
    const clearButton = document.getElementById('search-clear');
    if (clearButton) clearButton.classList.add('hidden');
};

window.triggerAddDirectory = function () {
    if (window.webkit?.messageHandlers?.directoryPicker) {
        window.webkit.messageHandlers.directoryPicker.postMessage({});
        return;
    }

    const path = prompt('Enter directory path:');
    if (path) {
        window.onDirectorySelected(path);
    }
};

window.onDirectorySelected = function (path) {
    if (!path || state.recordings.directories.includes(path)) return;
    state.recordings.directories.push(path);
    saveDirectories();
    renderDirectories();
    loadAllFiles(true);
};

window.onGoogleDriveDetected = function (path) {
    if (!path || state.recordings.directories.includes(path)) return;
    state.recordings.directories.push(path);
    saveDirectories();
    renderDirectories();
    loadAllFiles(true);
};

window.removeDirectory = function (index) {
    const path = state.recordings.directories[index];
    if (!path) return;
    if (window.recordPath && path === window.recordPath) {
        showAlert('The default recording folder cannot be removed.', 'warning');
        return;
    }
    state.recordings.directories.splice(index, 1);
    saveDirectories();
    renderDirectories();
    loadAllFiles(true);
};

window.toggleRecordingSelection = function (encodedPath, checked) {
    const path = decodeURIComponent(encodedPath);
    const selectedIndex = state.recordings.selectedFiles.indexOf(path);
    if (checked && selectedIndex === -1) {
        state.recordings.selectedFiles.push(path);
    } else if (!checked && selectedIndex !== -1) {
        state.recordings.selectedFiles.splice(selectedIndex, 1);
    }
    updateDeleteButton();
};

window.previewRecording = function (encodedPath) {
    const path = decodeURIComponent(encodedPath);
    if (window.webkit?.messageHandlers?.previewFile) {
        window.webkit.messageHandlers.previewFile.postMessage({ path });
        return;
    }
    console.log('Preview file:', path);
};

window.locateRecording = function (encodedPath) {
    const path = decodeURIComponent(encodedPath);
    if (window.webkit?.messageHandlers?.openDirectory) {
        window.webkit.messageHandlers.openDirectory.postMessage({ path });
        return;
    }
    console.log('Reveal in Finder:', path);
};

window.renameRecording = async function (encodedPath) {
    const path = decodeURIComponent(encodedPath);
    const current = state.recordings.files.find((file) => file.path === path);
    if (!current) return;

    const nextName = prompt('Rename recording', current.name);
    if (!nextName || nextName.trim() === '' || nextName === current.name) return;

    try {
        const response = await fetch(`${API_BASE}?action=rename_file`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ oldPath: path, newName: nextName.trim() })
        });
        const result = await response.json();
        if (!result.success) {
            throw new Error(result.error || 'Rename failed');
        }
        showAlert('Recording renamed.', 'success');
        await loadAllFiles(true);
    } catch (error) {
        console.error(error);
        showAlert(error.message || 'Rename failed', 'danger');
    }
};

window.deleteRecording = async function (encodedPath) {
    const path = decodeURIComponent(encodedPath);
    if (!confirm('Delete this recording? This cannot be undone.')) return;

    try {
        const response = await fetch(`${API_BASE}?action=delete_recordings`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ paths: [path] })
        });
        const result = await response.json();
        if (!result.success) {
            throw new Error(result.error || 'Delete failed');
        }
        showAlert('Recording deleted.', 'success');
        await loadAllFiles(true);
    } catch (error) {
        console.error(error);
        showAlert(error.message || 'Delete failed', 'danger');
    }
};

window.deleteSelectedRecordings = async function () {
    const paths = [...state.recordings.selectedFiles];
    if (paths.length === 0) return;
    if (!confirm(`Delete ${paths.length} recording(s)? This cannot be undone.`)) return;

    try {
        const response = await fetch(`${API_BASE}?action=delete_recordings`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ paths })
        });
        const result = await response.json();
        if (!result.success) {
            throw new Error(result.error || 'Delete failed');
        }
        state.recordings.selectedFiles = [];
        showAlert(`Deleted ${result.deleted_count || paths.length} recording(s).`, 'success');
        await loadAllFiles(true);
    } catch (error) {
        console.error(error);
        showAlert(error.message || 'Delete failed', 'danger');
    }
};

window.triggerImport = function () {
    if (window.webkit?.messageHandlers?.importFiles) {
        window.webkit.messageHandlers.importFiles.postMessage({
            directories: state.recordings.directories
        });
        return;
    }

    showAlert('Import is only available in the Mac app.', 'info');
};

window.onImportFinished = function (importedCount, skippedCount) {
    const parts = [`Imported ${importedCount} file(s)`];
    if (skippedCount > 0) {
        parts.push(`skipped ${skippedCount}`);
    }
    showAlert(parts.join(', ') + '.', 'success');
    loadAllFiles(true);
};

window.triggerRecordNow = function () {
    const button = document.getElementById('btn-record-now');
    if (!window.webkit?.messageHandlers) {
        showAlert('Recording is only available in the Mac app.', 'info');
        return;
    }

    if (state.isRecording) {
        if (button) button.innerHTML = '<span class="loading-spinner-mini"></span> Stopping...';
        window.webkit.messageHandlers.stopRecording.postMessage({});
    } else {
        if (button) button.innerHTML = '<span class="loading-spinner-mini"></span> Starting...';
        window.webkit.messageHandlers.startRecording.postMessage({});
    }
};

window.onRecordingStatus = function (isRecording, finalPath) {
    state.isRecording = isRecording;

    const liveIndicator = document.getElementById('recordings-live');
    if (liveIndicator) {
        liveIndicator.classList.toggle('hidden', !isRecording);
    }

    const recordButton = document.getElementById('btn-record-now');
    if (recordButton) {
        if (isRecording) {
            recordButton.innerHTML = '<span class="record-dot recording"></span> Stop Recording';
            recordButton.title = 'Stop Recording (^S)';
        } else {
            recordButton.innerHTML = '<span class="record-dot"></span> Record Now';
            recordButton.title = 'Start Recording (^R)';
        }
    }

    if (!isRecording && finalPath) {
        state.recordings.highlightPath = finalPath;
        loadAllFiles(true).then(() => {
            setTimeout(() => {
                state.recordings.highlightPath = null;
                renderRecordings();
            }, 5000);
        });
    }
};

window.selectedFilesCallback = function () {
    showAlert('Direct file picker is not used in the recordings-only shell.', 'info');
};
